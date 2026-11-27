require "test_helper"
require "base64"
require "openssl"

class CustomerIdentityTest < ActionDispatch::IntegrationTest
  setup do
    @secret = ENV["SECRET_KEY_BASE"]
    ENV["SECRET_KEY_BASE"] = SecureRandom.hex(64)
    @workspace = Workspace.create!(name: "Member support")
    @other_workspace = Workspace.create!(name: "Other support")
    @inbox = Inbox.create!(workspace: @workspace, name: "Main site")
    @other_inbox = Inbox.create!(workspace: @other_workspace, name: "Other site")
    @admin = agent_token(@workspace, "admin")
    @agent = agent_token(@workspace, "agent")
    @outsider = agent_token(@other_workspace, "admin")
    @sources = "/api/v1/workspaces/#{@workspace.id}/identity_sources"
    @messages = "/api/v1/visitor/conversation/messages"
    @conversations = "/api/v1/workspaces/#{@workspace.id}/conversations"
  end

  teardown do
    ENV["SECRET_KEY_BASE"] = @secret
  end

  test "administrators scope, reveal once, and rotate identity signing keys" do
    post @sources, params: { name: "Customers" }, headers: auth(@agent), as: :json
    assert_response :not_found
    post @sources, params: { name: "Customers" }, headers: auth(@outsider), as: :json
    assert_response :not_found

    source, key = create_source
    assert_not_equal key, IdentitySource.find(source).signing_key_ciphertext
    get @sources, headers: auth(@admin)
    assert_response :ok
    assert_equal [{ "id" => source, "name" => "Customers" }], response.parsed_body.fetch("identity_sources")
    refute_includes response.body, key
    patch binding_path(@other_workspace, @other_inbox), params: { identity_source_id: source }, headers: auth(@outsider), as: :json
    assert_response :not_found
    bind(@inbox, source)

    original = proof(source, key)
    token = member_session(original).fetch("token")
    post "#{@sources}/#{source}/rotate", headers: auth(@admin)
    assert_response :ok
    new_key = response.parsed_body.fetch("signing_key")
    assert_not_equal key, new_key
    get @messages, headers: auth(token)
    assert_response :unauthorized
    post session_path(@inbox), params: { identity_token: original }, as: :json
    assert_response :unauthorized
    assert member_session(proof(source, new_key)).fetch("token")
  end

  test "rejects forged, stale, excess lifetime and wrong audience member assertions" do
    source, key = create_source
    bind(@inbox, source)
    now = Time.current.to_i
    altered = proof(source, key).sub(/\.[^.]+\z/, ".invalid")
    proofs = [
      altered,
      proof(source, "other key"),
      proof(source, key, aud: @other_inbox.id),
      proof(source, key, iss: SecureRandom.uuid),
      proof(source, key, iat: now - 120, exp: now - 1),
      proof(source, key, exp: now + 800),
      proof(source, key, iat: now + 120, exp: now + 180)
    ]
    assert_no_difference ["Contact.count", "VisitorSession.count"] do
      proofs.each do |assertion|
        post session_path(@inbox), params: { identity_token: assertion }, as: :json
        assert_response :unauthorized
      end
    end
  end

  test "signed browsers share a customer and history while another member cannot read or send to it" do
    source, key = create_source
    bind(@inbox, source)
    assertion = proof(source, key, profile: { name: "Returning customer", email: "customer@example.test" })
    first = member_session(assertion)
    second = member_session(assertion)
    separate = member_session(proof(source, key, sub: "other-member", profile: { email: "customer@example.test" }))
    assert_equal first.fetch("contact_id"), second.fetch("contact_id")
    assert_not_equal first.fetch("contact_id"), separate.fetch("contact_id")
    assert_nil first["conversation"]

    request_id = SecureRandom.uuid
    initial = send_message(first.fetch("token"), request_id, "First question")
    old_id = initial.fetch("conversation_id")
    get @messages, headers: auth(second.fetch("token"))
    assert_response :ok
    assert_equal old_id, response.parsed_body.dig("conversation", "id")
    assert_equal [initial], response.parsed_body.fetch("messages")
    get @messages, params: { conversation_id: old_id }, headers: auth(separate.fetch("token"))
    assert_response :not_found
    post @messages, params: { conversation_id: old_id, client_message_id: SecureRandom.uuid, body: "Different visitor" },
      headers: auth(separate.fetch("token")), as: :json
    assert_response :not_found

    patch "#{@conversations}/#{old_id}", params: { status: "resolved" }, headers: auth(@agent), as: :json
    assert_response :ok
    post "/api/v1/visitor/conversations", params: { previous_conversation_id: old_id }, headers: auth(first.fetch("token")), as: :json
    assert_response :ok
    new_id = response.parsed_body.dig("conversation", "id")
    assert_not_equal old_id, new_id
    send_message(first.fetch("token"), SecureRandom.uuid, "Second question", conversation_id: new_id)
    post @messages, params: { conversation_id: old_id, client_message_id: request_id, body: "First question" },
      headers: auth(second.fetch("token")), as: :json
    assert_response :ok
    assert_equal initial, response.parsed_body.fetch("message")

    get "#{@conversations}/#{new_id}/customer", params: { limit: 1 }, headers: auth(@agent)
    assert_response :ok
    history = response.parsed_body
    assert_equal "Returning customer", history.dig("customer", "name")
    assert_equal true, history.dig("customer", "verified")
    assert_equal [new_id], history.fetch("conversations").pluck("id")
    get "#{@conversations}/#{new_id}/customer", params: { after: history.fetch("next_cursor") }, headers: auth(@agent)
    assert_response :ok
    assert_equal [old_id], response.parsed_body.fetch("conversations").pluck("id")
    get "#{@conversations}/#{new_id}/customer", headers: auth(@outsider)
    assert_response :not_found

    delete "/api/v1/visitor/session", headers: auth(first.fetch("token"))
    assert_response :no_content
    get @messages, headers: auth(first.fetch("token"))
    assert_response :unauthorized
    get @messages, headers: auth(second.fetch("token"))
    assert_response :ok
  end

  test "the same member identifier is scoped to its source, workspace, and inbox" do
    source, key = create_source
    second_source, second_key = create_source
    second_inbox = Inbox.create!(workspace: @workspace, name: "Separate brand")
    bind(@inbox, source)
    bind(second_inbox, second_source)
    first = member_session(proof(source, key))
    second = member_session(proof(second_source, second_key, aud: second_inbox.id), inbox: second_inbox)
    assert_not_equal first.fetch("contact_id"), second.fetch("contact_id")

    third_inbox = Inbox.create!(workspace: @workspace, name: "Same brand, second inbox")
    bind(third_inbox, source)
    third = member_session(proof(source, key, aud: third_inbox.id), inbox: third_inbox)
    assert_equal first.fetch("contact_id"), third.fetch("contact_id")
    message = send_message(first.fetch("token"), SecureRandom.uuid, "Inbox scoped")
    get @messages, params: { conversation_id: message.fetch("conversation_id") }, headers: auth(third.fetch("token"))
    assert_response :not_found

    post "/api/v1/workspaces/#{@other_workspace.id}/identity_sources", params: { name: "Other store" }, headers: auth(@outsider), as: :json
    assert_response :created
    foreign = response.parsed_body
    foreign_source = foreign.fetch("identity_source").fetch("id")
    patch binding_path(@other_workspace, @other_inbox), params: { identity_source_id: foreign_source }, headers: auth(@outsider), as: :json
    assert_response :ok
    other = member_session(proof(foreign_source, foreign.fetch("signing_key"), aud: @other_inbox.id), inbox: @other_inbox)
    assert_not_equal first.fetch("contact_id"), other.fetch("contact_id")
    get @messages, params: { conversation_id: message.fetch("conversation_id") }, headers: auth(other.fetch("token"))
    assert_response :not_found
  end

  private

  def create_source
    post @sources, params: { name: "Customers" }, headers: auth(@admin), as: :json
    assert_response :created
    response.parsed_body.values_at("identity_source", "signing_key").then { |source, key| [source.fetch("id"), key] }
  end

  def bind(inbox, source)
    patch binding_path(@workspace, inbox), params: { identity_source_id: source }, headers: auth(@admin), as: :json
    assert_response :ok
  end

  def binding_path(workspace, inbox)
    "/api/v1/workspaces/#{workspace.id}/inboxes/#{inbox.id}/identity_source"
  end

  def session_path(inbox)
    "/api/v1/inboxes/#{inbox.id}/member_sessions"
  end

  def member_session(assertion, inbox: @inbox)
    post session_path(inbox), params: { identity_token: assertion }, as: :json
    assert_response :created
    response.parsed_body
  end

  def proof(source, key, **claims)
    now = Time.current.to_i
    payload = { iss: source, aud: @inbox.id, sub: "member-42", iat: now, exp: now + 120 }.merge(claims)
    parts = [{ alg: "HS256", typ: "JWT" }, payload].map { |part| Base64.urlsafe_encode64(part.to_json, padding: false) }.join(".")
    signature = OpenSSL::HMAC.digest("SHA256", key, parts)
    "#{parts}.#{Base64.urlsafe_encode64(signature, padding: false)}"
  end

  def send_message(token, id, body, conversation_id: nil)
    post @messages, params: { client_message_id: id, body: body, conversation_id: conversation_id }, headers: auth(token), as: :json
    assert_response :created
    response.parsed_body.fetch("message")
  end

  def agent_token(workspace, role)
    user = User.create!(email: "agent-#{SecureRandom.hex(4)}@example.test", password: "test-password")
    Membership.create!(workspace: workspace, user: user, role: role)
    AgentSession.issue!(user: user).last
  end

  def auth(token)
    { "Authorization" => "Bearer #{token}" }
  end
end
