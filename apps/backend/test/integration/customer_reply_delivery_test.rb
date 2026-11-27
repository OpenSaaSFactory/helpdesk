require "test_helper"

class CustomerReplyDeliveryTest < ActionDispatch::IntegrationTest
  MAIL_ENV = {
    "HELPDESK_CUSTOMER_REPLY_ORIGIN" => "https://helpdesk.example.test",
    "HELPDESK_SMTP_HOST" => "smtp.example.test",
    "HELPDESK_SMTP_FROM" => "support@example.test",
    "HELPDESK_CUSTOMER_REPLY_DELAY_SECONDS" => "2"
  }.freeze

  setup do
    @previous_env = ENV.to_h.slice(*MAIL_ENV.keys)
    ENV.update(MAIL_ENV)
    @workspace = Workspace.create!(name: "Support")
    @inbox = Inbox.create!(workspace: @workspace, name: "Web", customer_reply_notifications_enabled: true)
    @owner = User.create!(email: "reply-agent@example.test", password: "test-password")
    Membership.create!(workspace: @workspace, user: @owner, role: "agent")
    _agent, @agent_token = AgentSession.issue!(user: @owner)
    @visitor, @visitor_token = VisitorSession.issue!(inbox: @inbox)
    visitor_message
    @conversation = @visitor.reload.conversation
    @preference = CustomerReplyPreference.for_conversation!(@conversation).enable!("customer@example.test")
    @presence_path = "/api/v1/visitor/conversations/#{@conversation.id}/reply_presence"
    @agent_path = "/api/v1/workspaces/#{@workspace.id}/conversations/#{@conversation.id}"
    @tab = SecureRandom.uuid
  end

  teardown do
    MAIL_ENV.each_key { |key| ENV[key] = @previous_env[key] }
  end

  test "public agent messages are grouped in the same transaction and retried writes do not create new mail" do
    client_id = SecureRandom.uuid
    assert_difference "CustomerReplyDelivery.count", 1 do
      first = agent_reply("첫 번째 답변", client_id: client_id)
      agent_reply("첫 번째 답변", client_id: client_id, status: :ok)
      second = agent_reply("두 번째 답변")
      delivery = CustomerReplyDelivery.find_by!(customer_reply_preference: @preference)
      assert_equal first.id, delivery.outbox_event.message_id
      assert_equal first.position, delivery.first_reply_position
      assert_equal second.position, delivery.latest_reply_position
    end

    patch @agent_path, params: { status: "resolved" }, headers: bearer(@agent_token), as: :json
    assert_response :ok
    visitor_message
    assert_equal 1, CustomerReplyDelivery.where(customer_reply_preference: @preference).count

    attempts = []
    job = sender { |arguments| attempts << arguments; :accepted }
    job.perform
    assert_empty attempts
    travel 3.seconds do
      job.perform
      job.perform
      assert_equal 1, attempts.length
      assert_equal "customer@example.test", attempts.first.fetch(:email)
      assert_match(%r{\Ahttps://helpdesk.example.test/customer/reply#reply=}, attempts.first.fetch(:reply_url))
      assert_equal "accepted", CustomerReplyDelivery.find_by!(customer_reply_preference: @preference).status

      get "#{@agent_path}/customer_reply_delivery", headers: bearer(@agent_token)
      assert_response :ok
      assert_equal({ "masked_email" => "c***@example.test", "status" => "accepted" }, response.parsed_body)
    end
  end

  test "only a visible agent reply advances read state and stale tab activity cannot reopen the tab" do
    first = agent_reply("First")
    second = agent_reply("Second")
    send_presence(active: true, sequence: 1, message_id: first.id)
    send_presence(active: true, sequence: 2, message_id: second.id)
    send_presence(active: true, sequence: 3, message_id: first.id)
    assert_equal second.position, @conversation.reload.customer_read_reply_position
    assert_equal "excluded", CustomerReplyDelivery.find_by!(customer_reply_preference: @preference).status

    visitor_id = @conversation.messages.where(sender_type: "visitor").first.id
    send_presence(active: true, sequence: 4, message_id: visitor_id, status: :not_found)
    send_presence(active: false, sequence: 5)
    send_presence(active: true, sequence: 4)
    refute CustomerReplyPresence.find_by!(conversation: @conversation, tab_id: @tab).active_until

    agent_reply("New unread span")
    travel 3.seconds do
      sender { :accepted }.perform
      assert_equal %w[excluded accepted], CustomerReplyDelivery.for_generation(@preference).order(:first_reply_position).pluck(:status)
    end
  end

  test "another still visible tab defers mail until all tabs leave" do
    another_tab = SecureRandom.uuid
    send_presence(active: true, sequence: 1)
    send_presence(active: true, sequence: 1, tab: another_tab)
    agent_reply("Wait for both tabs")
    count = 0
    job = sender { count += 1; :accepted }

    travel 3.seconds do
      send_presence(active: false, sequence: 2)
      job.perform
      assert_equal 0, count
      assert CustomerReplyDelivery.find_by!(customer_reply_preference: @preference).waiting_for_presence?

      send_presence(active: false, sequence: 2, tab: another_tab)
      job.perform
      assert_equal 1, count
    end
  end

  test "silent departure releases a lease without a close request" do
    send_presence(active: true, sequence: 1)
    agent_reply("The app was closed without a request")
    count = 0
    job = sender { count += 1; :accepted }

    travel 3.seconds do
      job.perform
      assert_equal 0, count
    end
    travel 91.seconds do
      job.perform
      assert_equal 1, count
      assert_equal "accepted", CustomerReplyDelivery.find_by!(customer_reply_preference: @preference).status
    end
  end

  test "dispatch suppresses queued email across a consent generation change" do
    agent_reply("Reply for an older email address")
    old_delivery = CustomerReplyDelivery.find_by!(customer_reply_preference: @preference)
    @preference.enable!("different@example.test")

    travel 3.seconds do
      sender { flunk "An earlier address must not be contacted" }.perform
      assert_equal "excluded", old_delivery.reload.status
    end
  end

  test "only known rejections retry and a lost dispatch acknowledgement remains unknown" do
    first = agent_reply("Try only known-unaccepted outcomes")
    reports = [:retryable, :unknown]
    attempts = []
    job = sender { |arguments| attempts << arguments; reports.shift }
    delivery = CustomerReplyDelivery.find_by!(customer_reply_preference: @preference)

    travel 3.seconds do
      job.perform
      assert_equal "pending", delivery.reload.status
      assert_equal 1, delivery.attempts
      job.perform
      assert_equal 1, attempts.length
    end
    travel 34.seconds do
      job.perform
      assert_equal "unknown", delivery.reload.status
      assert_equal attempts.first.fetch(:reply_url), attempts.last.fetch(:reply_url)
      assert_equal attempts.first.fetch(:delivery_id), attempts.last.fetch(:delivery_id)

      agent_reply("Same unread span")
      job.perform
      assert_equal 2, attempts.length
      assert_equal 1, CustomerReplyDelivery.for_generation(@preference).count
    end

    latest = @conversation.messages.where(sender_type: "agent").order(:position).last
    assert_operator latest.position, :>, first.position
    send_presence(active: true, sequence: 1, message_id: latest.id)
    send_presence(active: false, sequence: 2)
    agent_reply("New candidate")
    stranded = CustomerReplyDelivery.for_generation(@preference).order(:first_reply_position).last
    stranded.update!(status: "sending", attempts: 1, sending_started_at: 3.minutes.ago)
    job.perform
    assert_equal "unknown", stranded.reload.status
    assert_equal 2, attempts.length
  end

  test "disabled SMTP and historical replies do not create candidates" do
    @preference.revoke!
    agent_reply("Already stored before consent")
    @preference.enable!("customer@example.test")
    assert_empty CustomerReplyDelivery.for_generation(@preference)

    ENV.delete("HELPDESK_SMTP_HOST")
    agent_reply("SMTP disabled")
    assert_empty CustomerReplyDelivery.for_generation(@preference)
  end

  test "a later reply starts a fresh email group after known failures and exclusions" do
    message = agent_reply("Initial candidate")
    %w[failed excluded pending].each do |status|
      previous = CustomerReplyDelivery.for_generation(@preference).find_by!(first_reply_position: message.position)
      attributes = { status: status }
      attributes[:created_at] = 25.hours.ago if status == "pending"
      previous.update!(attributes)

      assert_difference "CustomerReplyDelivery.count", 1 do
        message = agent_reply("A new reply after #{status}")
      end
      current = CustomerReplyDelivery.for_generation(@preference).find_by!(first_reply_position: message.position)
      assert_equal "pending", current.status
      assert_equal status == "pending" ? "excluded" : status, previous.reload.status
    end

    assert_no_difference "CustomerReplyDelivery.count" do
      agent_reply("Another reply in the replacement group")
    end
  end

  test "configured conversations track presence before opt-in and disabled installs leave no presence data" do
    @preference.destroy!
    @inbox.update!(customer_reply_notifications_enabled: false)
    send_presence(active: true, sequence: 1)
    assert_empty CustomerReplyPresence.where(conversation: @conversation)

    @inbox.update!(customer_reply_notifications_enabled: true)
    ENV.delete("HELPDESK_SMTP_HOST")
    send_presence(active: true, sequence: 2)
    assert_empty CustomerReplyPresence.where(conversation: @conversation)

    ENV.update(MAIL_ENV)
    send_presence(active: true, sequence: 3)
    assert_equal 3, CustomerReplyPresence.find_by!(conversation: @conversation, tab_id: @tab).sequence
    assert_nil CustomerReplyPreference.find_by(conversation: @conversation)
  end

  test "other visitor credentials and workspaces cannot affect the reply preferences and delivery status" do
    other_workspace = Workspace.create!(name: "Private")
    other_inbox = Inbox.create!(workspace: other_workspace, name: "Web")
    _other_visitor, other_token = VisitorSession.issue!(inbox: other_inbox)
    send_presence(active: true, sequence: 1, token: other_token, status: :not_found)
    assert_empty CustomerReplyPresence.where(conversation: @conversation)

    other_agent = User.create!(email: "other-reply-agent@example.test", password: "test-password")
    Membership.create!(workspace: other_workspace, user: other_agent, role: "agent")
    _other_agent_session, other_agent_token = AgentSession.issue!(user: other_agent)
    get "#{@agent_path}/customer_reply_delivery", headers: bearer(other_agent_token)
    assert_response :not_found
  end

  private

  def bearer(token)
    { "Authorization" => "Bearer #{token}" }
  end

  def visitor_message
    post "/api/v1/visitor/conversation/messages", params: { client_message_id: SecureRandom.uuid, body: "Customer question" },
      headers: bearer(@visitor_token), as: :json
    assert_response :created
  end

  def agent_reply(body, client_id: SecureRandom.uuid, status: :created)
    post "#{@agent_path}/messages", params: { client_message_id: client_id, body: body }, headers: bearer(@agent_token), as: :json
    assert_response status
    Message.find(response.parsed_body.fetch("message").fetch("id"))
  end

  def send_presence(active:, sequence:, message_id: nil, tab: @tab, token: @visitor_token, status: :no_content)
    patch @presence_path, params: { active: active, sequence: sequence, tab_id: tab, message_id: message_id },
      headers: bearer(token), as: :json
    assert_response status
  end

  def sender(&block)
    Class.new(DeliverCustomerReplyJob) do
      define_method(:send_reply) { |**arguments| block.call(arguments) }
    end.new
  end
end
