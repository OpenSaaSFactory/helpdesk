require "test_helper"

class FirstMessageTest < ActionDispatch::IntegrationTest
  VISITOR_MESSAGES = "/api/v1/visitor/conversation/messages"
  AGENT_SESSIONS = "/api/v1/agent/sessions"
  PASSWORD = "helpdesk-integration-password"

  setup do
    @workspace = Workspace.create!(name: "Support")
    @inbox = Inbox.create!(workspace: @workspace, name: "Website")
    @agent = User.create!(email: "agent@example.test", password: PASSWORD)
    Membership.create!(workspace: @workspace, user: @agent, role: "agent")
  end

  test "a visitor sends the first message and an authorized agent can read it" do
    visitor_headers = issue_visitor

    assert_no_difference "Conversation.count" do
      get VISITOR_MESSAGES, headers: visitor_headers
      assert_response :ok
      assert_empty response.parsed_body.fetch("messages")
    end

    client_message_id = SecureRandom.uuid
    assert_difference ["Conversation.count", "Message.count", "OutboxEvent.count"], 1 do
      post VISITOR_MESSAGES, headers: visitor_headers, as: :json,
        params: { client_message_id: client_message_id, body: "Is my order on the way?" }
      assert_response :created
    end

    sent_message = response.parsed_body.fetch("message")
    assert_equal client_message_id, sent_message.fetch("client_message_id")
    assert_equal "Is my order on the way?", sent_message.fetch("body")
    assert_operator Time.iso8601(sent_message.fetch("created_at")), :<=, Time.current

    message = Message.find(sent_message.fetch("id"))
    conversation = message.conversation
    event = OutboxEvent.find_by!(message_id: message.id)
    assert_equal @workspace.id, message.workspace_id
    assert_equal @inbox.id, conversation.inbox_id
    assert_equal conversation.id, sent_message.fetch("conversation_id")
    assert_equal @workspace.id, event.workspace_id
    assert_equal "message.created", event.event_type
    assert_equal conversation.id, event.payload.fetch("conversation_id")
    assert_equal message.id, event.payload.fetch("message_id")
    assert_nil event.published_at

    get VISITOR_MESSAGES, headers: visitor_headers
    assert_response :ok
    assert_equal [sent_message], response.parsed_body.fetch("messages")

    agent_headers = sign_in_as_agent
    get workspace_conversations(@workspace), headers: agent_headers
    assert_response :ok
    assert_equal [conversation.id], response.parsed_body.fetch("conversations").pluck("id")
    assert_equal [@inbox.id], response.parsed_body.fetch("conversations").pluck("inbox_id")

    get workspace_messages(@workspace, conversation.id), headers: agent_headers
    assert_response :ok
    assert_equal [sent_message], response.parsed_body.fetch("messages")
  end

  test "retry returns the stored message and changed content conflicts" do
    visitor_headers = issue_visitor
    payload = { client_message_id: SecureRandom.uuid, body: "Hello" }
    post VISITOR_MESSAGES, headers: visitor_headers, params: payload, as: :json
    assert_response :created
    original_message = response.parsed_body.fetch("message")

    assert_no_difference ["Conversation.count", "Message.count", "OutboxEvent.count"] do
      post VISITOR_MESSAGES, headers: visitor_headers, params: payload, as: :json
      assert_response :ok
      assert_equal original_message, response.parsed_body.fetch("message")

      post VISITOR_MESSAGES, headers: visitor_headers, params: payload.merge(body: "Changed"), as: :json
      assert_response :conflict
    end

    assert_equal "Hello", Message.find(original_message.fetch("id")).body
  end

  test "sessions in the same inbox see only their own conversation" do
    first_visitor = issue_visitor
    second_visitor = issue_visitor
    client_message_id = SecureRandom.uuid

    post VISITOR_MESSAGES, headers: first_visitor,
      params: { client_message_id: client_message_id, body: "First visitor" }, as: :json
    assert_response :created
    first_message = response.parsed_body.fetch("message")

    get VISITOR_MESSAGES, headers: second_visitor
    assert_response :ok
    assert_empty response.parsed_body.fetch("messages")

    post VISITOR_MESSAGES, headers: second_visitor,
      params: { client_message_id: client_message_id, body: "Second visitor" }, as: :json
    assert_response :created
    second_message = response.parsed_body.fetch("message")
    refute_equal first_message.fetch("conversation_id"), second_message.fetch("conversation_id")

    get VISITOR_MESSAGES, headers: second_visitor
    assert_response :ok
    assert_equal [second_message], response.parsed_body.fetch("messages")
  end

  test "an agent cannot read other workspace conversations through either workspace path" do
    other_workspace = Workspace.create!(name: "Other support")
    other_inbox = Inbox.create!(workspace: other_workspace, name: "Other website")
    other_visitor = issue_visitor(other_inbox)
    post VISITOR_MESSAGES, headers: other_visitor,
      params: { client_message_id: SecureRandom.uuid, body: "Other workspace" }, as: :json
    assert_response :created
    foreign_conversation_id = response.parsed_body.fetch("message").fetch("conversation_id")

    agent_headers = sign_in_as_agent
    get workspace_conversations(@workspace), headers: agent_headers
    assert_response :ok
    assert_empty response.parsed_body.fetch("conversations")

    get workspace_conversations(other_workspace), headers: agent_headers
    assert_response :not_found

    get workspace_messages(other_workspace, foreign_conversation_id), headers: agent_headers
    assert_response :not_found

    get workspace_messages(@workspace, foreign_conversation_id), headers: agent_headers
    assert_response :not_found
  end

  test "expired or wrong audience bearer credentials cannot access messages" do
    visitor_session, visitor_token = VisitorSession.issue!(inbox: @inbox)
    agent_session, agent_token = AgentSession.issue!(user: @agent)

    get VISITOR_MESSAGES, headers: bearer(agent_token)
    assert_response :unauthorized
    get workspace_conversations(@workspace), headers: bearer(visitor_token)
    assert_response :unauthorized

    visitor_session.update!(expires_at: 1.second.ago)
    agent_session.update!(expires_at: 1.second.ago)

    get workspace_conversations(@workspace), headers: bearer(agent_token)
    assert_response :unauthorized

    assert_no_difference ["Conversation.count", "Message.count", "OutboxEvent.count"] do
      post VISITOR_MESSAGES, headers: bearer(visitor_token),
        params: { client_message_id: SecureRandom.uuid, body: "Expired" }, as: :json
      assert_response :unauthorized
    end
  end

  test "an incorrect password does not issue an agent session" do
    assert_no_difference "AgentSession.count" do
      post AGENT_SESSIONS, params: { email: @agent.email, password: "incorrect-password" }, as: :json
      assert_response :unauthorized
    end
  end

  test "invalid client identifiers and bodies create no records" do
    headers = issue_visitor
    invalid_payloads = [
      { client_message_id: "not-a-uuid", body: "Hello" },
      { client_message_id: SecureRandom.uuid, body: " " },
      { client_message_id: SecureRandom.uuid, body: 42 },
      { client_message_id: SecureRandom.uuid, body: "a" * 4001 }
    ]

    assert_no_difference ["Conversation.count", "Message.count", "OutboxEvent.count"] do
      invalid_payloads.each do |payload|
        post VISITOR_MESSAGES, headers: headers, params: payload, as: :json
        assert_response 422
      end
    end
  end

  test "malformed JSON creates no records and reports a bad request" do
    headers = issue_visitor.merge("Content-Type" => "application/json")

    assert_no_difference ["Conversation.count", "Message.count", "OutboxEvent.count"] do
      post VISITOR_MESSAGES, headers: headers, params: "{"
      assert_response :bad_request
      assert_equal "invalid_json", response.parsed_body.dig("error", "code")
    end
  end

  test "message pagination preserves chronological order and stays within the visitor session" do
    visitor_headers = issue_visitor
    earlier = send_text(visitor_headers, "Earlier")
    later = send_text(visitor_headers, "Later")
    outside = send_text(issue_visitor, "Another visitor")

    get VISITOR_MESSAGES, headers: visitor_headers, params: { limit: 1 }
    assert_response :ok
    assert_equal [earlier], response.parsed_body.fetch("messages")
    cursor = response.parsed_body.fetch("next_cursor")
    assert_equal earlier.fetch("id"), cursor

    get VISITOR_MESSAGES, headers: visitor_headers, params: { limit: 1, after: cursor }
    assert_response :ok
    assert_equal [later], response.parsed_body.fetch("messages")
    assert_nil response.parsed_body.fetch("next_cursor")

    get VISITOR_MESSAGES, headers: visitor_headers, params: { after: outside.fetch("id") }
    assert_response 422
  end

  private

  def send_text(visitor_headers, body)
    post VISITOR_MESSAGES, headers: visitor_headers,
      params: { client_message_id: SecureRandom.uuid, body: body }, as: :json
    assert_response :created
    response.parsed_body.fetch("message")
  end

  def issue_visitor(inbox = @inbox)
    post "/api/v1/inboxes/#{inbox.id}/visitor_sessions", as: :json
    assert_response :created
    assert_operator Time.iso8601(response.parsed_body.fetch("expires_at")), :>, Time.current
    bearer(response.parsed_body.fetch("token"))
  end

  def sign_in_as_agent
    post AGENT_SESSIONS, params: { email: @agent.email, password: PASSWORD }, as: :json
    assert_response :created
    assert_operator Time.iso8601(response.parsed_body.fetch("expires_at")), :>, Time.current
    bearer(response.parsed_body.fetch("token"))
  end

  def bearer(token)
    { "Authorization" => "Bearer #{token}" }
  end

  def workspace_conversations(workspace)
    "/api/v1/workspaces/#{workspace.id}/conversations"
  end

  def workspace_messages(workspace, conversation_id)
    "#{workspace_conversations(workspace)}/#{conversation_id}/messages"
  end
end
