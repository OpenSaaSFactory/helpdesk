require "test_helper"

class AgentInboxTest < ActionDispatch::IntegrationTest
  include ActionCable::TestHelper

  setup do
    @workspace = Workspace.create!(name: "Customer support")
    @inbox = @workspace.inboxes.create!(name: "Website")
    @agent, @agent_headers = create_agent(@workspace, "agent")
    @other_agent, @other_headers = create_agent(@workspace, "other")
    _, @outside_headers = create_agent(Workspace.create!(name: "Separate company"), "outside")
    @path = "/api/v1/workspaces/#{@workspace.id}/conversations"
  end

  test "read positions stay independent and cannot move backwards or past the submitted message" do
    visitor = issue_visitor
    first = send_customer_message(visitor)
    second = send_customer_message(visitor)
    third = send_customer_message(visitor)
    conversation = first.conversation
    state_path = "#{@path}/#{conversation.id}"

    assert_difference "OutboxEvent.where(event_type: 'conversation.read_changed').count", 1 do
      patch "#{state_path}/read", params: { message_id: second.id }, headers: @agent_headers, as: :json
      assert_response :ok
      assert_equal({ "last_read_message_id" => second.id, "unread_count" => 1 }, response.parsed_body)
      patch "#{state_path}/read", params: { message_id: first.id }, headers: @agent_headers, as: :json
      assert_response :ok
      assert_equal({ "last_read_message_id" => second.id, "unread_count" => 1 }, response.parsed_body)
    end
    read_event = conversation.outbox_events.where(event_type: "conversation.read_changed").sole
    assert_equal @agent.id, read_event.payload.fetch("user_id")

    get state_path, headers: @other_headers
    assert_response :ok
    assert_equal 3, response.parsed_body.dig("conversation", "unread_count")
    assert_nil response.parsed_body.dig("conversation", "last_read_message_id")

    patch "#{state_path}/read", params: { message_id: third.id }, headers: @agent_headers, as: :json
    assert_response :ok
    assert_equal 0, response.parsed_body.fetch("unread_count")
  end

  test "only inbound messages from an accessible conversation advance a read position" do
    first = send_customer_message(issue_visitor)
    other = send_customer_message(issue_visitor)
    reply = PersistConversationMessage.call(
      conversation: first.conversation, agent: @agent, client_message_id: SecureRandom.uuid, body: "Hello!"
    ).message
    state_path = "#{@path}/#{first.conversation_id}"

    assert_no_difference "ConversationRead.count" do
      [reply.id, other.id].each do |id|
        patch "#{state_path}/read", params: { message_id: id }, headers: @agent_headers, as: :json
        assert_response :not_found
      end
      patch "#{state_path}/read", params: { message_id: first.id }, headers: @outside_headers, as: :json
      assert_response :not_found
      get state_path, headers: @outside_headers
      assert_response :not_found
    end

    get state_path, headers: @agent_headers
    assert_response :ok
    assert_equal 1, response.parsed_body.dig("conversation", "unread_count")
  end

  test "read changes publish only to the same agent's personal stream" do
    visitor = issue_visitor
    message = send_customer_message(visitor)
    PublishOutboxJob.new.perform
    own_stream = HelpdeskChannel.agent_notifications_stream(@workspace.id, @agent.id)
    other_stream = HelpdeskChannel.agent_notifications_stream(@workspace.id, @other_agent.id)
    visitor_stream = HelpdeskChannel.visitor_stream(visitor.id)
    workspace_stream = HelpdeskChannel.workspace_stream(@workspace.id)

    patch "#{@path}/#{message.conversation_id}/read", params: { message_id: message.id }, headers: @agent_headers, as: :json
    assert_response :ok
    assert_broadcast_on(own_stream, type: "conversation.read_changed", conversation_id: message.conversation_id) do
      assert_no_broadcasts(other_stream) do
        assert_no_broadcasts(visitor_stream) do
          assert_no_broadcasts(workspace_stream) { PublishOutboxJob.new.perform }
        end
      end
    end
  end

  test "inbox filters are applied before pagination and cursor survives losing its anchor" do
    older = send_customer_message(issue_visitor)
    recent = send_customer_message(issue_visitor)
    assigned = send_customer_message(issue_visitor)
    assigned.conversation.update!(assignee: @agent)
    resolved = send_customer_message(issue_visitor)
    resolved.conversation.update!(status: :resolved)

    query = { view: "unassigned", status: "open", unread: "true", limit: 1 }
    get @path, params: query, headers: @agent_headers
    assert_response :ok
    assert_equal [recent.conversation_id], response.parsed_body.fetch("conversations").pluck("id")
    assert_equal 2, response.parsed_body.fetch("unread_conversation_count")
    cursor = response.parsed_body.fetch("next_cursor")
    assert cursor.present?

    recent.conversation.update!(assignee: @other_agent)
    get @path, params: query.merge(cursor: cursor), headers: @agent_headers
    assert_response :ok
    assert_equal [older.conversation_id], response.parsed_body.fetch("conversations").pluck("id")
    assert_equal 1, response.parsed_body.fetch("unread_conversation_count")
    assert_nil response.parsed_body.fetch("next_cursor")

    get @path, params: query.merge(view: "all", cursor: cursor), headers: @agent_headers
    assert_response 422
    get @path, params: query.merge(cursor: cursor), headers: @other_headers
    assert_response 422

    get @path, params: { view: "mine" }, headers: @agent_headers
    assert_response :ok
    assert_equal [assigned.conversation_id], response.parsed_body.fetch("conversations").pluck("id")
    assert_equal 1, response.parsed_body.fetch("unread_conversation_count")
  end

  test "legacy conversation paging keeps its original ordering and shape" do
    old_visitor = issue_visitor
    older = send_customer_message(old_visitor)
    newer = send_customer_message(issue_visitor)
    send_customer_message(old_visitor)

    get @path, params: { limit: 1 }, headers: @agent_headers
    assert_response :ok
    assert_equal older.conversation_id, response.parsed_body.fetch("next_cursor")
    first = response.parsed_body.fetch("conversations").first
    assert_equal older.conversation_id, first.fetch("id")
    assert_not first.key?("unread_count")
    assert_not response.parsed_body.key?("unread_conversation_count")

    get @path, params: { limit: 1, after: older.conversation_id }, headers: @agent_headers
    assert_response :ok
    assert_equal [newer.conversation_id], response.parsed_body.fetch("conversations").pluck("id")

    get @path, params: { view: "all" }, headers: @agent_headers
    assert_response :ok
    assert_equal [older.conversation_id, newer.conversation_id], response.parsed_body.fetch("conversations").pluck("id")
  end

  test "position paging and the migration baseline separate historical messages from new unread ones" do
    visitor = issue_visitor
    baseline = send_customer_message(visitor)
    baseline.conversation.update!(legacy_read_position: baseline.position)
    current = send_customer_message(visitor)
    reply = PersistConversationMessage.call(
      conversation: baseline.conversation, agent: @agent, client_message_id: SecureRandom.uuid, body: "Hello!"
    ).message
    messages_path = "#{@path}/#{baseline.conversation_id}/messages"

    get messages_path, params: { order: "position", limit: 2 }, headers: @agent_headers
    assert_response :ok
    assert_equal [baseline.id, current.id], response.parsed_body.fetch("messages").pluck("id")
    assert_equal [1, 2], response.parsed_body.fetch("messages").pluck("position")
    assert_equal current.id, response.parsed_body.fetch("next_cursor")

    get messages_path, params: { order: "position", after: current.id, limit: 2 }, headers: @agent_headers
    assert_response :ok
    assert_equal [reply.id], response.parsed_body.fetch("messages").pluck("id")
    assert_equal [3], response.parsed_body.fetch("messages").pluck("position")

    get "#{@path}/#{baseline.conversation_id}", headers: @agent_headers
    assert_response :ok
    assert_equal baseline.id, response.parsed_body.dig("conversation", "last_read_message_id")
    assert_equal 1, response.parsed_body.dig("conversation", "unread_count")
  end

  private

  def create_agent(workspace, label)
    agent = User.create!(email: "#{label}@example.test", password: "test-password")
    Membership.create!(workspace: workspace, user: agent, role: "agent")
    _, token = AgentSession.issue!(user: agent)
    [agent, { "Authorization" => "Bearer #{token}" }]
  end

  def issue_visitor
    VisitorSession.issue!(inbox: @inbox).first
  end

  def send_customer_message(visitor)
    CreateVisitorMessage.call(visitor_session: visitor, client_message_id: SecureRandom.uuid, body: "Question").message
  end
end
