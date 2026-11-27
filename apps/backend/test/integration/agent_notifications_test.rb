require "test_helper"

class AgentNotificationsTest < ActionDispatch::IntegrationTest
  include ActionCable::TestHelper

  setup do
    @workspace = Workspace.create!(name: "Support")
    @other_workspace = Workspace.create!(name: "Other team")
    @inbox = Inbox.create!(workspace: @workspace, name: "Website")
    @agent, @agent_token = create_agent(@workspace, "agent")
    @teammate, @teammate_token = create_agent(@workspace, "teammate")
    @outsider, @outsider_token = create_agent(@other_workspace, "outsider")
    @visitor, @visitor_token = VisitorSession.issue!(inbox: @inbox)
    @path = "/api/v1/workspaces/#{@workspace.id}/notifications"
  end

  test "first customer messages create one private notification per current workspace agent" do
    client_message_id = SecureRandom.uuid
    conversation = send_customer_message(client_message_id).conversation
    assert_no_difference "AgentNotification.count" do
      send_customer_message(client_message_id)
      send_customer_message
    end

    get @path, headers: bearer(@agent_token)
    assert_response :ok
    assert_equal 1, response.parsed_body.fetch("unread_count")
    notification = response.parsed_body.fetch("notifications").sole
    assert_equal "conversation_started", notification.fetch("type")
    assert_equal conversation.id, notification.fetch("conversation_id")
    assert_nil notification.fetch("read_at")

    agent_id = notification.fetch("id")
    get "#{@path}/#{agent_id}", headers: bearer(@teammate_token)
    assert_response :not_found
    patch "#{@path}/#{agent_id}", headers: bearer(@teammate_token)
    assert_response :not_found
    get @path, headers: bearer(@outsider_token)
    assert_response :not_found
    get @path, headers: bearer(@visitor_token)
    assert_response :unauthorized

    agent_stream = HelpdeskChannel.agent_notifications_stream(@workspace.id, @agent.id)
    teammate_stream = HelpdeskChannel.agent_notifications_stream(@workspace.id, @teammate.id)
    outsider_stream = HelpdeskChannel.agent_notifications_stream(@workspace.id, @outsider.id)
    assert_no_broadcasts(outsider_stream) do
      assert_broadcast_on(agent_stream, { type: "notification.changed" }) do
        assert_broadcast_on(teammate_stream, { type: "notification.changed" }) { PublishOutboxJob.new.perform }
      end
    end
    # Re-running the outbox worker cannot create a second notification.
    assert_no_difference "AgentNotification.count" do
      assert_no_broadcasts(agent_stream) { PublishOutboxJob.new.perform }
    end

    patch "#{@path}/#{agent_id}", headers: bearer(@agent_token)
    assert_response :ok
    read_at = response.parsed_body.dig("notification", "read_at")
    assert read_at
    assert_no_difference "OutboxEvent.count" do
      patch "#{@path}/#{agent_id}", headers: bearer(@agent_token)
      assert_response :ok
      assert_equal read_at, response.parsed_body.dig("notification", "read_at")
    end
    assert_no_broadcasts(HelpdeskChannel.workspace_stream(@workspace.id)) do
      assert_no_broadcasts(HelpdeskChannel.visitor_stream(@visitor.id)) do
        assert_no_broadcasts(teammate_stream) do
          assert_broadcast_on(agent_stream, { type: "notification.changed" }) { PublishOutboxJob.new.perform }
        end
      end
    end

    get @path, headers: bearer(@agent_token)
    assert_equal 0, response.parsed_body.fetch("unread_count")
    get @path, headers: bearer(@teammate_token)
    assert_equal 1, response.parsed_body.fetch("unread_count")
    @workspace.memberships.find_by!(user: @teammate).destroy!
    get @path, headers: bearer(@teammate_token)
    assert_response :not_found
  end

  test "notifications follow actual assignment and customer-triggered reopening at event time" do
    conversation = send_customer_message.conversation
    workflow = "/api/v1/workspaces/#{@workspace.id}/conversations/#{conversation.id}"
    assert_difference "AgentNotification.count", 1 do
      patch workflow, params: { assignee_id: @teammate.id }, headers: bearer(@agent_token), as: :json
      assert_response :ok
    end
    assert_no_difference "AgentNotification.count" do
      patch workflow, params: { assignee_id: @teammate.id, status: "resolved" }, headers: bearer(@agent_token), as: :json
      assert_response :ok
      post "#{workflow}/messages", params: { client_message_id: SecureRandom.uuid, body: "Agent reply" },
        headers: bearer(@agent_token), as: :json
      assert_response :created
    end

    assert_difference "AgentNotification.count", 1 do
      send_customer_message
    end
    patch workflow, params: { status: "resolved" }, headers: bearer(@agent_token), as: :json
    assert_response :ok
    assert_difference "AgentNotification.count", 1 do
      send_customer_message
    end
    assert_no_difference "AgentNotification.count" do
      patch workflow, params: { assignee_id: @agent.id }, headers: bearer(@agent_token), as: :json
      assert_response :ok
      patch workflow, params: { assignee_id: nil, status: "resolved" }, headers: bearer(@agent_token), as: :json
      assert_response :ok
    end
    assert_difference "AgentNotification.count", 2 do
      send_customer_message
    end
    PublishOutboxJob.new.perform

    get @path, headers: bearer(@agent_token)
    assert_equal %w[conversation_reopened conversation_started], response.parsed_body.fetch("notifications").pluck("type")
    get @path, headers: bearer(@teammate_token), params: { limit: 2 }
    assert_equal %w[conversation_reopened conversation_reopened], response.parsed_body.fetch("notifications").pluck("type")
    cursor = response.parsed_body.fetch("next_cursor")
    assert cursor
    assert_equal 5, response.parsed_body.fetch("unread_count")
    get @path, headers: bearer(@teammate_token), params: { after: cursor }
    assert_equal %w[customer_message conversation_assigned conversation_started], response.parsed_body.fetch("notifications").pluck("type")
    assert_nil response.parsed_body.fetch("next_cursor")
  end

  private

  def create_agent(workspace, name)
    user = User.create!(email: "#{name}@example.test", password: "test-password")
    Membership.create!(workspace: workspace, user: user, role: "agent")
    _session, token = AgentSession.issue!(user: user)
    [user, token]
  end

  def bearer(token)
    { "Authorization" => "Bearer #{token}" }
  end

  def send_customer_message(message_id = SecureRandom.uuid)
    CreateVisitorMessage.call(visitor_session: @visitor, client_message_id: message_id, body: "Customer message").message
  end
end
