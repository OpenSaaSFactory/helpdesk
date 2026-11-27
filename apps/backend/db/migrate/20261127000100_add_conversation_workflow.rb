class AddConversationWorkflow < ActiveRecord::Migration[8.1]
  def change
    add_column :conversations, :status, :string, null: false, default: "open"
    add_column :conversations, :assignee_id, :uuid
    add_check_constraint :conversations, "status IN ('open', 'resolved')", name: "conversations_valid_status"
    add_foreign_key :conversations, :memberships,
      column: [:workspace_id, :assignee_id], primary_key: [:workspace_id, :user_id]
    add_index :conversations, [:workspace_id, :assignee_id], where: "assignee_id IS NOT NULL"

    add_reference :messages, :sender_user, type: :uuid, foreign_key: { to_table: :users }
    remove_check_constraint :messages, "sender_type = 'visitor'", name: "messages_valid_sender_type"
    add_check_constraint :messages,
      "(sender_type = 'visitor' AND sender_user_id IS NULL) OR (sender_type = 'agent' AND sender_user_id IS NOT NULL)",
      name: "messages_valid_sender_identity"
    remove_index :messages, [:conversation_id, :client_message_id], unique: true
    add_index :messages, [:conversation_id, :client_message_id], unique: true,
      where: "sender_type = 'visitor'", name: "index_messages_visitor_retry"
    add_index :messages, [:conversation_id, :sender_user_id, :client_message_id], unique: true,
      where: "sender_type = 'agent'", name: "index_messages_agent_retry"
    add_index :messages, [:workspace_id, :conversation_id, :id], unique: true,
      name: "index_messages_on_workspace_conversation_and_id"

    add_column :outbox_events, :conversation_id, :uuid
    reversible do |direction|
      direction.up do
        execute <<~SQL
          UPDATE outbox_events
          SET conversation_id = messages.conversation_id
          FROM messages
          WHERE outbox_events.message_id = messages.id
        SQL
      end
    end
    change_column_null :outbox_events, :conversation_id, false
    change_column_null :outbox_events, :message_id, true
    remove_foreign_key :outbox_events, :messages, column: [:workspace_id, :message_id],
      primary_key: [:workspace_id, :id]
    add_foreign_key :outbox_events, :messages,
      column: [:workspace_id, :conversation_id, :message_id], primary_key: [:workspace_id, :conversation_id, :id]
    add_foreign_key :outbox_events, :conversations,
      column: [:workspace_id, :conversation_id], primary_key: [:workspace_id, :id]
    add_index :outbox_events, [:workspace_id, :conversation_id]
  end
end
