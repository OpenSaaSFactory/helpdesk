require "test_helper"

class CreateVisitorMessageTest < ActiveSupport::TestCase
  test "an outbox write failure rolls back the first conversation and message" do
    workspace = Workspace.create!(name: "Support")
    inbox = Inbox.create!(workspace: workspace, name: "Website")
    visitor_session, = VisitorSession.issue!(inbox: inbox)

    # The test transaction removes this constraint when the test finishes.
    ApplicationRecord.connection.execute(<<~SQL)
      ALTER TABLE outbox_events
      ADD CONSTRAINT reject_test_outbox_insert CHECK (false) NOT VALID
    SQL

    assert_no_difference ["Conversation.count", "Message.count", "OutboxEvent.count"] do
      error = assert_raises ActiveRecord::StatementInvalid do
        CreateVisitorMessage.call(visitor_session: visitor_session, client_message_id: SecureRandom.uuid, body: "Hello")
      end

      assert_match "reject_test_outbox_insert", error.message
    end
  end
end
