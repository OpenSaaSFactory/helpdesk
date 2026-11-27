require "test_helper"

class PublishOutboxJobTest < ActiveSupport::TestCase
  include ActionCable::TestHelper

  test "publishes only an invalidation to the conversation's workspace and visitor streams" do
    workspace = Workspace.create!(name: "Outbox support")
    inbox = Inbox.create!(workspace: workspace, name: "Web chat")
    visitor, = VisitorSession.issue!(inbox: inbox)
    result = CreateVisitorMessage.call(visitor_session: visitor, client_message_id: SecureRandom.uuid, body: "Private message")
    event = OutboxEvent.find_by!(message_id: result.message.id)
    workspace_stream = HelpdeskChannel.workspace_stream(workspace.id)
    visitor_stream = HelpdeskChannel.visitor_stream(visitor.id)
    notification = { type: "message.created", conversation_id: result.message.conversation_id }

    assert_broadcast_on(workspace_stream, notification) do
      assert_broadcast_on(visitor_stream, notification) do
        PublishOutboxJob.new.perform
      end
    end
    assert event.reload.published_at

    assert_no_broadcasts(workspace_stream) do
      assert_no_broadcasts(visitor_stream) do
        PublishOutboxJob.new.perform
      end
    end
  end
end
