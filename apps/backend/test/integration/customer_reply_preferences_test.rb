require "test_helper"

class CustomerReplyPreferencesTest < ActionDispatch::IntegrationTest
  MAIL_ENV = {
    "HELPDESK_CUSTOMER_REPLY_ORIGIN" => "https://helpdesk.example.test",
    "HELPDESK_SMTP_HOST" => "localhost",
    "HELPDESK_SMTP_PORT" => "1025",
    "HELPDESK_SMTP_SECURITY" => "plain",
    "HELPDESK_SMTP_FROM" => "helpdesk@example.test"
  }.freeze

  setup do
    @previous_environment = ENV.to_h.slice(*MAIL_ENV.keys)
    ENV.update(MAIL_ENV)
    @workspace = Workspace.create!(name: "Customer replies")
    @inbox = Inbox.create!(workspace: @workspace, name: "Support")
    @admin_token = agent_token(@workspace, role: "admin")
    @agent_token = agent_token(@workspace, role: "agent")
    @outsider_token = agent_token(Workspace.create!(name: "Independent"), role: "admin")
    @settings = "/api/v1/workspaces/#{@workspace.id}/inboxes/#{@inbox.id}/customer_reply_notifications"
    @visitor, @token = VisitorSession.issue!(inbox: @inbox)
    @conversation = first_conversation(@visitor)
    @endpoint = "/api/v1/visitor/conversations/#{@conversation.id}/reply_notifications"
  end

  teardown do
    MAIL_ENV.each_key { |key| ENV[key] = @previous_environment[key] }
  end

  test "only the scoped admin can enable a configured inbox, and member inboxes need a support page" do
    [@agent_token, @outsider_token].each do |token|
      patch @settings, params: { enabled: true }, headers: bearer(token), as: :json
      assert_response :not_found
    end

    ENV.delete("HELPDESK_SMTP_HOST")
    patch @settings, params: { enabled: true }, headers: bearer(@admin_token), as: :json
    assert_response 422
    get @endpoint, headers: bearer(@token)
    assert_response :ok
    assert_equal({ "available" => false, "enabled" => false, "masked_email" => nil }, response.parsed_body)
    assert_no_difference "CustomerEmailChallenge.count" do
      post "#{@endpoint}/challenge", params: { email: "inquirer@example.test" }, headers: bearer(@token), as: :json
      assert_response 422
    end

    ENV.update(MAIL_ENV)
    assert CustomerReplyMailer.configuration
    source = IdentitySource.create!(workspace: @workspace, name: "Members", signing_key_ciphertext: "fixture")
    @inbox.update!(identity_source: source)
    [nil, "https://example.test@other.test/help", "https://example.test/help#other", "http://other.test/help"].each do |url|
      patch @settings, params: { enabled: true, return_url: url }, headers: bearer(@admin_token), as: :json
      assert_response 422
    end

    settings = enable_inbox(return_url: "https://customers.example.test/help")
    assert_equal({ "configured" => true, "enabled" => true, "return_url" => "https://customers.example.test/help" }, settings)
  end

  test "an anonymous visitor verifies one address for the exact conversation and can revoke it" do
    enable_inbox
    _other_session, other_token = VisitorSession.issue!(inbox: @inbox)
    get @endpoint, headers: bearer(other_token)
    assert_response :not_found
    post "#{@endpoint}/challenge", params: { email: "inquirer@example.test" }, headers: bearer(other_token), as: :json
    assert_response :not_found

    challenge = issue("inquirer@Example.test")
    code = delivery_code(challenge)
    refute_equal code, challenge.reload.code_digest
    assert_nil challenge.code_ciphertext

    verify(challenge, "wrong")
    assert_response 422
    assert_equal 1, challenge.reload.attempts
    verify(challenge, code)
    assert_response :ok
    assert_equal({ "available" => true, "enabled" => true, "masked_email" => "i***@example.test" }, response.parsed_body)
    refute_includes response.body, "inquirer"
    preference = CustomerReplyPreference.find_by!(conversation: @conversation)
    assert_equal "inquirer@example.test", preference.email
    refute_equal preference.email, preference.email_ciphertext
    assert_equal @conversation.messages.maximum(:position), preference.enabled_after_position
    refute_nil challenge.reload.used_at
    assert_nil challenge.email_ciphertext
    verify(challenge, code)
    assert_response 422

    delete @endpoint, headers: bearer(@token)
    assert_response :no_content
    refute preference.reload.enabled?
    assert_nil preference.email
    get @endpoint, headers: bearer(@token)
    assert_response :ok
    refute response.parsed_body.fetch("enabled")
  end

  test "changing email invalidates the existing generation and never enables an unverified replacement" do
    enable_inbox
    first = issue("first@example.test")
    verify(first, delivery_code(first))
    assert_response :ok
    preference = CustomerReplyPreference.find_by!(conversation: @conversation)
    first_generation = preference.generation

    second = issue("second@example.test")
    refute preference.reload.enabled?
    assert_operator preference.generation, :>, first_generation
    second_code = delivery_code(second)
    third = issue("next@example.test")
    assert second.reload.invalidated_at
    verify(second, second_code)
    assert_response 422
    verify(third, delivery_code(third))
    assert_response :ok
    assert_equal "next@example.test", preference.reload.email
  end

  test "the profile email alone never enables delivery and only the issuing member session can verify" do
    source = IdentitySource.create!(workspace: @workspace, name: "Members", signing_key_ciphertext: "fixture")
    @inbox.update!(identity_source: source)
    enable_inbox(return_url: "https://customers.example.test/help")
    contact = Contact.create!(workspace: @workspace, identity_source: source, external_member_id: "member", email: "profile@example.test")
    @visitor, @token = VisitorSession.issue_member!(inbox: @inbox.reload, contact: contact)
    @conversation = first_conversation(@visitor)
    @endpoint = "/api/v1/visitor/conversations/#{@conversation.id}/reply_notifications"
    _other_widget, other_token = VisitorSession.issue_member!(inbox: @inbox, contact: contact)

    get @endpoint, headers: bearer(@token)
    assert_response :ok
    assert_equal false, response.parsed_body.fetch("enabled")
    assert_nil response.parsed_body.fetch("masked_email")
    challenge = issue("profile@example.test")
    code = delivery_code(challenge)
    verify(challenge, code, token: other_token)
    assert_response 422
    assert_equal 0, challenge.reload.attempts
    verify(challenge, code)
    assert_response :ok
    get @endpoint, headers: bearer(other_token)
    assert_response :ok
    assert response.parsed_body.fetch("enabled")

    empty_conversation = contact.conversations.create!(workspace: @workspace, inbox: @inbox)
    post "/api/v1/visitor/conversations/#{empty_conversation.id}/reply_notifications/challenge",
      params: { email: contact.email }, headers: bearer(@token), as: :json
    assert_response 422
    refute CustomerReplyPreference.exists?(conversation: empty_conversation)
  end

  test "expiry, failed code limits, and issuance rate limits persist" do
    now = Time.current
    travel_to(now.change(min: now.min.div(10) * 10 + 1, sec: 0))
    enable_inbox
    expired = issue("expired@example.test")
    code = delivery_code(expired)
    travel 11.minutes do
      verify(expired, code)
      assert_response 422
      DeliverCustomerEmailChallengesJob.new.perform
      assert_nil expired.reload.email_ciphertext
    end

    challenge = issue("attempts@example.test")
    correct = delivery_code(challenge)
    5.times do
      verify(challenge, "wrong")
      assert_response 422
    end
    verify(challenge, correct)
    assert_response 422
    assert_equal 5, challenge.reload.attempts

    3.times { issue("rate-limit@example.test") }
    post "#{@endpoint}/challenge", params: { email: "different@example.test" }, headers: bearer(@token), as: :json
    assert_response 429
    assert_equal "verification_rate_limited", response.parsed_body.dig("error", "code")
  end

  test "challenge worker retries a definite non-acceptance and retains only its digest after acceptance is uncertain" do
    enable_inbox
    challenge = issue("transport@example.test")
    code = challenge.code
    sends = []
    job = DeliverCustomerEmailChallengesJob.new
    job.define_singleton_method(:send_code) do |attempt|
      sends << attempt
      sends.one? ? :retryable : :unknown
    end

    job.perform
    job.perform
    assert_equal ["pending", 1], [challenge.reload.delivery_status, sends.length]
    travel 1.minute do
      job.perform
      job.perform
      assert_equal ["unknown", 2], [challenge.reload.delivery_status, sends.length]
      assert_nil challenge.code_ciphertext
      assert_equal [code, code], sends.map(&:code)
      verify(challenge, code)
      assert_response :ok
    end
  end

  private

  def enable_inbox(return_url: nil)
    patch @settings, params: { enabled: true, return_url: return_url }, headers: bearer(@admin_token), as: :json
    assert_response :ok
    response.parsed_body.dig("inbox", "customer_reply_notifications")
  end

  def first_conversation(session)
    result = CreateVisitorMessage.call(visitor_session: session, client_message_id: SecureRandom.uuid, body: "Question")
    result.message.conversation
  end

  def issue(email)
    post "#{@endpoint}/challenge", params: { email: email }, headers: bearer(@token), as: :json
    assert_response :accepted
    CustomerEmailChallenge.find(response.parsed_body.fetch("challenge_id"))
  end

  def verify(challenge, code, token: @token)
    post "#{@endpoint}/verify", params: { challenge_id: challenge.id, code: code }, headers: bearer(token), as: :json
  end

  def delivery_code(challenge)
    sent = []
    job = DeliverCustomerEmailChallengesJob.new
    job.define_singleton_method(:send_code) do |attempt|
      sent << attempt
      :accepted
    end
    job.perform
    assert_equal "accepted", challenge.reload.delivery_status
    sent.fetch(0).code
  end

  def agent_token(workspace, role:)
    user = User.create!(email: "#{SecureRandom.hex(8)}@example.test", password: "test-password")
    Membership.create!(workspace: workspace, user: user, role: role)
    _session, token = AgentSession.issue!(user: user)
    token
  end

  def bearer(token)
    { "Authorization" => "Bearer #{token}" }
  end
end
