require "test_helper"

class AgentWebPushTest < ActionDispatch::IntegrationTest
  setup do
    vapid = WebPush.generate_key
    @environment = {
      "HELPDESK_WEB_PUSH_PUBLIC_KEY" => vapid.public_key,
      "HELPDESK_WEB_PUSH_PRIVATE_KEY" => vapid.private_key,
      "HELPDESK_WEB_PUSH_SUBJECT" => "mailto:admin@example.test"
    }
    @previous_environment = ENV.to_h.slice(*@environment.keys)
    ENV.update(@environment)
    @workspace = Workspace.create!(name: "Customer support")
    @inbox = Inbox.create!(workspace: @workspace, name: "Website")
    @owner = User.create!(email: "push@example.test", password: "test-password")
    @membership = Membership.create!(workspace: @workspace, user: @owner, role: "agent")
    @session, @token = AgentSession.issue!(user: @owner)
    @subscription_path = "/api/v1/agent/web_push/subscriptions"
  end

  teardown do
    @environment.each_key { |key| ENV[key] = @previous_environment[key] }
  end

  test "web push is optional and registration accepts browser data and remains idempotent" do
    ENV.delete("HELPDESK_WEB_PUSH_PRIVATE_KEY")
    get "/api/v1/agent/web_push", headers: bearer(@token)
    assert_response :ok
    assert_nil response.parsed_body.fetch("public_key")
    post @subscription_path, params: browser_subscription, headers: bearer(@token), as: :json
    assert_response 422

    ENV.update(@environment)
    get "/api/v1/agent/web_push", headers: bearer(@token)
    assert_response :ok
    assert_equal @environment.fetch("HELPDESK_WEB_PUSH_PUBLIC_KEY"), response.parsed_body.fetch("public_key")
    subscription = browser_subscription
    id = enroll(subscription)
    post @subscription_path, params: subscription, headers: bearer(@token), as: :json
    assert_response :ok
    assert_equal id, response.parsed_body.fetch("id")
    assert_equal [id], AgentPushSubscription.where(agent_session: @session).pluck(:id)
  end

  test "registration rejects unsupported providers, malformed public keys and expired subscriptions" do
    payload = browser_subscription
    [
      payload.merge(endpoint: "https://127.0.0.1/send/token"),
      payload.merge(endpoint: "http://fcm.googleapis.com/send/token"),
      payload.merge(endpoint: "https://fcm.googleapis.com:4443/send/token"),
      payload.merge(endpoint: "https://fcm.googleapis.com.attacker.example/send/token"),
      payload.merge(endpoint: "https://example.test@fcm.googleapis.com/send/token"),
      payload.merge(keys: { p256dh: "invalid", auth: "invalid" }),
      payload.merge(expirationTime: 1)
    ].each do |invalid|
      post @subscription_path, params: invalid, headers: bearer(@token), as: :json
      assert_response 422
    end
    assert_empty AgentPushSubscription.where(agent_session: @session)
  end

  test "another session of the same account can disable one opaque subscription but other accounts cannot" do
    id = enroll(browser_subscription)
    separate_device_id = enroll(browser_subscription)
    other_user = User.create!(email: "other-push@example.test", password: "test-password")
    _other_session, other_token = AgentSession.issue!(user: other_user)
    delete "#{@subscription_path}/#{id}", headers: bearer(other_token)
    assert_response :not_found

    _new_session, new_token = AgentSession.issue!(user: @owner)
    delete "#{@subscription_path}/#{id}", headers: bearer(new_token)
    assert_response :no_content
    assert AgentPushSubscription.find(id).revoked_at
    assert AgentPushSubscription.find(separate_device_id).active?
  end

  test "explicit sign out revokes its device and login even after natural session expiry" do
    id = enroll(browser_subscription)
    _other_session, other_token = AgentSession.issue!(user: @owner)
    other_id = enroll(browser_subscription, token: other_token)
    @session.update!(expires_at: 1.minute.ago)
    assert AgentPushSubscription.find(id).active?

    delete "/api/v1/agent/session", headers: bearer(@token)
    assert_response :no_content
    assert AgentPushSubscription.find(id).revoked_at
    assert AgentPushSubscription.find(other_id).active?
    assert_nil AgentSession.authenticate(@token)
    assert AgentSession.authenticate(other_token)
  end

  test "outbox schedules exact recipients and retries an expired login's device without duplicating delivery records" do
    id = enroll(browser_subscription)
    @session.update!(expires_at: 1.minute.ago)
    send_first_message
    assert_difference "AgentPushDelivery.count", 1 do
      PublishOutboxJob.new.perform
      PublishOutboxJob.new.perform
    end
    delivery = AgentPushDelivery.find_by!(agent_push_subscription_id: id)
    response = Net::HTTPTooManyRequests.new("1.1", "429", "Too Many Requests")
    response["Retry-After"] = "120"
    sent = []

    job = delivery_job do |subscription:, notification:, **|
      sent << [subscription.id, notification.id]
      response
    end
    job.perform
    assert_equal "pending", delivery.reload.status
    assert_equal 1, delivery.attempts
    assert_operator delivery.next_attempt_at, :>, 1.minute.from_now
    job.perform
    assert_equal 1, sent.size

    travel 3.minutes do
      response = Net::HTTPCreated.new("1.1", "201", "Created")
      job.perform
      job.perform
      assert_equal "delivered", delivery.reload.status
      assert_equal 2, delivery.attempts
      assert_equal [[id, delivery.agent_notification_id]] * 2, sent
    end
  end

  test "delivery skips revoked devices or removed members and retires expired provider endpoints" do
    revoked_id = enroll(browser_subscription)
    active_id = enroll(browser_subscription)
    send_first_message
    PublishOutboxJob.new.perform
    delete "#{@subscription_path}/#{revoked_id}", headers: bearer(@token)
    assert_response :no_content

    contacted = []
    job = delivery_job do |subscription:, **|
      contacted << subscription.id
      Net::HTTPGone.new("1.1", "410", "Gone")
    end
    job.perform
    assert_equal [active_id], contacted
    assert AgentPushSubscription.find(active_id).revoked_at
    assert_equal ["skipped"], AgentPushDelivery.where(agent_push_subscription_id: [revoked_id, active_id]).distinct.pluck(:status)

    member_removed_id = enroll(browser_subscription)
    send_first_message
    PublishOutboxJob.new.perform
    assert AgentPushDelivery.due.exists?(agent_push_subscription_id: member_removed_id)
    @membership.destroy!
    job.perform
    assert_equal [active_id], contacted
    assert_not AgentPushDelivery.exists?(agent_push_subscription_id: member_removed_id)
  end

  private

  def bearer(token)
    { "Authorization" => "Bearer #{token}" }
  end

  def browser_subscription
    {
      endpoint: "https://fcm.googleapis.com/fcm/send/#{SecureRandom.hex(16)}",
      expirationTime: nil,
      keys: { p256dh: WebPush.generate_key.public_key, auth: SecureRandom.urlsafe_base64(16) }
    }
  end

  def enroll(payload, token: @token)
    post @subscription_path, params: payload, headers: bearer(token), as: :json
    assert_response :created
    response.parsed_body.fetch("id")
  end

  def send_first_message
    visitor, = VisitorSession.issue!(inbox: @inbox)
    CreateVisitorMessage.call(visitor_session: visitor, client_message_id: SecureRandom.uuid, body: "Customer message")
  end

  def delivery_job(&send)
    job = DeliverAgentPushJob.new
    job.define_singleton_method(:send_push, &send)
    job
  end
end
