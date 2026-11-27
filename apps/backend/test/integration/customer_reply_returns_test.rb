require "test_helper"

class CustomerReplyReturnsTest < ActionDispatch::IntegrationTest
  PATH = "/api/v1/customer_reply"
  EMAIL = "reader@example.test"
  SITE = "https://shop.example.test/help?locale=ko"
  VISITOR_MESSAGES = "/api/v1/visitor/conversation/messages"

  setup do
    @environment = {
      "SECRET_KEY_BASE" => SecureRandom.hex(64),
      "HELPDESK_CUSTOMER_REPLY_ORIGIN" => "https://helpdesk.example.test",
      "HELPDESK_SMTP_HOST" => "smtp.example.test",
      "HELPDESK_SMTP_FROM" => "helpdesk@example.test"
    }
    @previous_environment = ENV.to_h.slice(*@environment.keys)
    ENV.update(@environment)
    @workspace = Workspace.create!(name: "Reply support")
    @inbox = Inbox.create!(
      workspace: @workspace, name: "Website", customer_reply_notifications_enabled: true, customer_reply_return_url: SITE
    )
    @original_session, @original_token = VisitorSession.issue!(inbox: @inbox)
    message = CreateVisitorMessage.call(visitor_session: @original_session, client_message_id: SecureRandom.uuid, body: "First question").message
    @conversation = message.conversation
    @preference = CustomerReplyPreference.for_conversation!(@conversation).enable!(EMAIL)
    @delivery = Struct.new(:id).new(SecureRandom.uuid)
    @links = CustomerReplyAccess.issue!(preference: @preference, delivery: @delivery)
    @reply = reference(@links, "reply")
    @unsubscribe = reference(@links, "unsubscribe")
    @agent = User.create!(email: "agent-#{SecureRandom.hex(8)}@example.test", password: "test-password")
    PersistConversationMessage.call(conversation: @conversation, client_message_id: SecureRandom.uuid, body: "Answer", agent: @agent)
  end

  teardown do
    @environment.each_key { |key| ENV[key] = @previous_environment[key] }
  end

  test "link preview has no side effects and opens exactly the original visitor conversation" do
    assert_equal @links, CustomerReplyAccess.issue!(preference: @preference, delivery: @delivery)
    refute_equal @reply, @unsubscribe
    assert_equal "/customer/reply", URI.parse(@links.fetch(:reply_url)).path
    assert_nil URI.parse(@links.fetch(:reply_url)).query

    assert_no_difference ["CustomerEmailChallenge.count", "CustomerReplySession.count"] do
      post "#{PATH}/preview", params: { reference: @reply }, as: :json
      assert_response :ok
      assert_equal "no-store", response.headers["Cache-Control"]
      assert_equal "no-referrer", response.headers["Referrer-Policy"]
      value = response.parsed_body
      assert_equal %w[method support_url], value.keys.sort
      assert_equal "anonymous", value["method"]
      site = URI.parse(value.fetch("support_url"))
      assert_equal "locale=ko", site.query
      assert_equal({ "helpdesk_reply" => @reply, "inbox" => @inbox.id, "mode" => "guest" }, URI.decode_www_form(site.fragment).to_h)
    end

    post "#{PATH}/open", params: { reference: @reply }, headers: bearer(@original_token), as: :json
    assert_response :ok
    assert_equal @conversation.id, response.parsed_body.dig("conversation", "id")
    _other_session, other_token = VisitorSession.issue!(inbox: @inbox)
    post "#{PATH}/open", params: { reference: @reply }, headers: bearer(other_token), as: :json
    assert_response :not_found
    post "#{PATH}/preview", params: { reference: @unsubscribe }, as: :json
    assert_response :not_found
    post "#{PATH}/unsubscribe", params: { reference: @reply }, as: :json
    assert_response :not_found
    assert @preference.reload.enabled?
  end

  test "guest email code creates a one-thread session and cannot be replayed after use or revocation" do
    assert_no_difference "CustomerEmailChallenge.count" do
      post "#{PATH}/challenge", params: { reference: @reply, email: "unrelated@example.test" }, as: :json
      assert_response :accepted
    end
    challenge = issue_guest_challenge
    body = { reference: @reply, email: EMAIL, code: challenge.code }
    invalid_code = challenge.code == "000000" ? "000001" : "000000"
    post "#{PATH}/session", params: body.merge(code: invalid_code), as: :json
    assert_response :unauthorized
    assert_equal 1, challenge.reload.attempts

    post "#{PATH}/session", params: body, as: :json
    assert_response :created
    assert_equal @conversation.id, response.parsed_body.dig("conversation", "id")
    returned_token = response.parsed_body.fetch("token")
    post "#{PATH}/session", params: body, as: :json
    assert_response :unauthorized

    get "#{PATH}/messages", params: { limit: 1 }, headers: bearer(returned_token)
    assert_response :ok
    assert_equal ["First question"], response.parsed_body.fetch("messages").pluck("body")
    get "#{PATH}/messages", params: { after: response.parsed_body.fetch("next_cursor") }, headers: bearer(returned_token)
    assert_response :ok
    assert_equal ["Answer"], response.parsed_body.fetch("messages").pluck("body")
    get VISITOR_MESSAGES, headers: bearer(returned_token)
    assert_response :unauthorized

    message = { client_message_id: SecureRandom.uuid, body: "I saw the answer." }
    post "#{PATH}/messages", params: message, headers: bearer(returned_token), as: :json
    assert_response :created
    assert_equal @conversation.id, response.parsed_body.dig("message", "conversation_id")
    post "#{PATH}/messages", params: message, headers: bearer(returned_token), as: :json
    assert_response :ok

    post "#{PATH}/unsubscribe", params: { reference: @unsubscribe }, as: :json
    assert_response :no_content
    refute @preference.reload.enabled?
    post "#{PATH}/preview", params: { reference: @reply }, as: :json
    assert_response :not_found
    get "#{PATH}/messages", headers: bearer(returned_token)
    assert_response :unauthorized
    get VISITOR_MESSAGES, headers: bearer(@original_token)
    assert_response :ok
  end

  test "guest challenge and short grant expire independently of the email reference" do
    challenge = issue_guest_challenge
    body = { reference: @reply, email: EMAIL, code: challenge.code }
    travel 11.minutes do
      post "#{PATH}/session", params: body, as: :json
      assert_response :unauthorized
    end

    access = CustomerReplyAccess.find_reference!(@reply, purpose: "reply")
    _session, token = CustomerReplySession.issue!(access:)
    travel 31.minutes do
      get "#{PATH}/messages", headers: bearer(token)
      assert_response :unauthorized
      post "#{PATH}/preview", params: { reference: @reply }, as: :json
      assert_response :ok
    end
    travel 31.days do
      post "#{PATH}/preview", params: { reference: @reply }, as: :json
      assert_response :not_found
    end
  end

  test "changing a verified email revokes previous links and grants while the preference stays enabled" do
    access = CustomerReplyAccess.find_reference!(@reply, purpose: "reply")
    _session, token = CustomerReplySession.issue!(access:)
    @preference.enable!("new-reader@example.test")
    assert @preference.enabled?

    post "#{PATH}/preview", params: { reference: @reply }, as: :json
    assert_response :not_found
    post "#{PATH}/unsubscribe", params: { reference: @unsubscribe }, as: :json
    assert_response :not_found
    get "#{PATH}/messages", headers: bearer(token)
    assert_response :unauthorized

    links = CustomerReplyAccess.issue!(preference: @preference, delivery: Struct.new(:id).new(SecureRandom.uuid))
    reply = reference(links, "reply")
    assert_no_difference "CustomerEmailChallenge.count" do
      post "#{PATH}/challenge", params: { reference: reply, email: EMAIL }, as: :json
      assert_response :accepted
    end
    post "#{PATH}/preview", params: { reference: reply }, as: :json
    assert_response :ok
  end

  test "member notification opens an older exact conversation only for the same customer and inbox" do
    source = IdentitySource.create!(
      workspace: @workspace, name: "Store login", signing_key_ciphertext: IdentitySigningKey.encrypt("key")
    )
    member_inbox = Inbox.create!(
      workspace: @workspace, identity_source: source, name: "Members", customer_reply_notifications_enabled: true,
      customer_reply_return_url: SITE
    )
    secondary_inbox = Inbox.create!(workspace: @workspace, identity_source: source, name: "Second install")
    member = Contact.create!(workspace: @workspace, identity_source: source, external_member_id: "original-member")
    other = Contact.create!(workspace: @workspace, identity_source: source, external_member_id: "other-member")
    older = Conversation.create!(workspace: @workspace, inbox: member_inbox, contact: member, status: "resolved")
    newer = Conversation.create!(workspace: @workspace, inbox: member_inbox, contact: member)
    target = CustomerReplyPreference.for_conversation!(older).enable!(EMAIL)
    links = CustomerReplyAccess.issue!(preference: target, delivery: Struct.new(:id).new(SecureRandom.uuid))
    member_reply = reference(links, "reply")
    session, member_token = VisitorSession.issue_member!(inbox: member_inbox, contact: member)
    _other_session, other_token = VisitorSession.issue_member!(inbox: member_inbox, contact: other)
    _secondary_session, secondary_token = VisitorSession.issue_member!(inbox: secondary_inbox, contact: member)
    assert_equal newer.id, session.current_conversation_id

    post "#{PATH}/preview", params: { reference: member_reply }, as: :json
    assert_response :ok
    assert_equal "member", response.parsed_body.fetch("method")
    post "#{PATH}/open", params: { reference: member_reply }, headers: bearer(member_token), as: :json
    assert_response :ok
    assert_equal older.id, response.parsed_body.dig("conversation", "id")
    assert_equal newer.id, session.reload.current_conversation_id

    [other_token, secondary_token, @original_token].each do |wrong_token|
      post "#{PATH}/open", params: { reference: member_reply }, headers: bearer(wrong_token), as: :json
      assert_response :not_found
    end
    assert_no_difference "CustomerEmailChallenge.count" do
      post "#{PATH}/challenge", params: { reference: member_reply, email: EMAIL }, as: :json
      assert_response :accepted
    end
  end

  private

  def issue_guest_challenge
    assert_difference "CustomerEmailChallenge.count", 1 do
      post "#{PATH}/challenge", params: { reference: @reply, email: EMAIL }, as: :json
      assert_response :accepted
    end
    challenge = @preference.customer_email_challenges.find_by!(purpose: "return")
    challenge.update!(delivery_status: "accepted")
    challenge
  end

  def reference(links, purpose)
    URI.decode_www_form(URI.parse(links.fetch("#{purpose}_url".to_sym)).fragment).to_h.fetch(purpose)
  end

  def bearer(token)
    { "Authorization" => "Bearer #{token}" }
  end
end
