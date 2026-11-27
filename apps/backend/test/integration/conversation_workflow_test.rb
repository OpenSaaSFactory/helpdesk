require "test_helper"

class ConversationWorkflowTest < ActionDispatch::IntegrationTest
  setup do
    @workspace = Workspace.create!(name: "Customer support")
    @other_workspace = Workspace.create!(name: "Another team")
    inbox = Inbox.create!(workspace: @workspace, name: "Website")
    @agent = create_agent(@workspace, "agent")
    @assignee = create_agent(@workspace, "assignee")
    @outsider = create_agent(@other_workspace, "outsider")
    _, @agent_token = AgentSession.issue!(user: @agent)
    _, @outsider_token = AgentSession.issue!(user: @outsider)
    @visitor, @visitor_token = VisitorSession.issue!(inbox: inbox)
    message = CreateVisitorMessage.call(visitor_session: @visitor, client_message_id: SecureRandom.uuid, body: "Hello").message
    @conversation = message.conversation
    @path = "/api/v1/workspaces/#{@workspace.id}/conversations/#{@conversation.id}"
  end

  test "an agent can discover their workspace and available assignees" do
    get "/api/v1/agent/workspaces", headers: auth(@agent_token)
    assert_response :ok
    assert_equal [@workspace.id], response.parsed_body.fetch("workspaces").pluck("id")

    get "/api/v1/workspaces/#{@workspace.id}/members", headers: auth(@agent_token)
    assert_response :ok
    assert_equal [@agent.id, @assignee.id], response.parsed_body.fetch("members").pluck("id")
  end

  test "an agent assigns resolves and reopens a conversation" do
    assert_difference "OutboxEvent.count", 3 do
      patch @path, params: { assignee_id: @assignee.id }, headers: auth(@agent_token), as: :json
      assert_response :ok
      assert_equal @assignee.id, response.parsed_body.dig("conversation", "assignee_id")

      patch @path, params: { status: "resolved" }, headers: auth(@agent_token), as: :json
      assert_response :ok
      assert @conversation.reload.resolved?

      patch @path, params: { status: "open", assignee_id: nil }, headers: auth(@agent_token), as: :json
      assert_response :ok
      assert @conversation.reload.open?
      assert_nil @conversation.assignee_id
    end
    assert_equal %w[conversation.changed], @conversation.outbox_events.where(message_id: nil).distinct.pluck(:event_type)
  end

  test "the visitor sees an agent reply and new messages reopen the conversation" do
    patch @path, params: { status: "resolved" }, headers: auth(@agent_token), as: :json
    assert_response :ok
    payload = { client_message_id: SecureRandom.uuid, body: "How can I help?" }
    assert_difference ["Message.count", "OutboxEvent.count"], 1 do
      post "#{@path}/messages", params: payload, headers: auth(@agent_token), as: :json
      assert_response :created
      assert_equal "agent", response.parsed_body.dig("message", "sender_type")
      post "#{@path}/messages", params: payload, headers: auth(@agent_token), as: :json
      assert_response :ok
      post "#{@path}/messages", params: payload.merge(body: "Changed"), headers: auth(@agent_token), as: :json
      assert_response :conflict
    end
    assert @conversation.reload.open?
    assert_equal @agent.id, @conversation.messages.find_by!(sender_type: "agent").sender_user_id

    get "/api/v1/visitor/conversation/messages", headers: auth(@visitor_token)
    assert_response :ok
    assert_equal ["Hello", "How can I help?"], response.parsed_body.fetch("messages").pluck("body")

    patch @path, params: { status: "resolved" }, headers: auth(@agent_token), as: :json
    post "/api/v1/visitor/conversation/messages", params: { client_message_id: SecureRandom.uuid, body: "Thanks" },
      headers: auth(@visitor_token), as: :json
    assert_response :created
    assert @conversation.reload.open?
  end

  test "cross-workspace agents cannot assign, resolve, reply, or list members" do
    assert_no_difference ["Message.count", "OutboxEvent.count"] do
      patch @path, params: { assignee_id: @outsider.id }, headers: auth(@agent_token), as: :json
      assert_response 422
      patch @path, params: { status: "resolved" }, headers: auth(@outsider_token), as: :json
      assert_response :not_found
      post "#{@path}/messages", params: { client_message_id: SecureRandom.uuid, body: "Wrong workspace" },
        headers: auth(@outsider_token), as: :json
      assert_response :not_found
      get "/api/v1/workspaces/#{@workspace.id}/members", headers: auth(@outsider_token)
      assert_response :not_found
    end
    assert @conversation.reload.open?
    assert_nil @conversation.assignee_id
  end

  private

  def auth(token)
    { "Authorization" => "Bearer #{token}" }
  end

  def create_agent(workspace, name)
    user = User.create!(email: "#{name}@example.test", password: "test-password")
    Membership.create!(workspace: workspace, user: user, role: "agent")
    user
  end
end
