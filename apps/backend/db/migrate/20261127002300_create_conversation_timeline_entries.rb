class CreateConversationTimelineEntries < ActiveRecord::Migration[8.1]
  ORIGINAL_NOTIFICATION_KINDS = "kind IN ('conversation_started', 'conversation_reopened', 'customer_message', 'conversation_assigned')"
  NOTIFICATION_KINDS = "kind IN ('conversation_started', 'conversation_reopened', 'customer_message', 'conversation_assigned', 'conversation_mentioned')"

  def change
    create_table :conversation_timeline_entries, id: :uuid do |t|
      t.uuid :workspace_id, null: false
      t.uuid :conversation_id, null: false
      t.uuid :author_user_id, null: false
      t.string :kind, null: false
      t.uuid :client_request_id
      t.text :body
      t.jsonb :details, null: false
      t.datetime :created_at, null: false

      t.index [:conversation_id, :created_at, :id], name: "index_conversation_timeline_entries_order"
      t.index [:workspace_id, :conversation_id, :id], unique: true, name: "index_conversation_timeline_entries_scope"
      t.index [:conversation_id, :author_user_id, :client_request_id], unique: true,
        where: "client_request_id IS NOT NULL", name: "index_conversation_timeline_entries_request"
      t.check_constraint <<~SQL.squish, name: "conversation_timeline_entries_valid_kind_and_fields"
        (kind = 'internal_note' AND client_request_id IS NOT NULL AND body IS NOT NULL AND char_length(body) BETWEEN 1 AND 4000)
        OR (kind = 'assignment_changed' AND client_request_id IS NULL AND body IS NULL)
      SQL
    end
    add_foreign_key :conversation_timeline_entries, :conversations,
      column: [:workspace_id, :conversation_id], primary_key: [:workspace_id, :id], on_delete: :cascade

    add_column :agent_notifications, :timeline_entry_id, :uuid
    add_index :agent_notifications, [:workspace_id, :conversation_id, :timeline_entry_id],
      where: "timeline_entry_id IS NOT NULL", name: "index_agent_notifications_timeline_entry"
    add_foreign_key :agent_notifications, :conversation_timeline_entries,
      column: [:workspace_id, :conversation_id, :timeline_entry_id],
      primary_key: [:workspace_id, :conversation_id, :id], on_delete: :cascade
    remove_check_constraint :agent_notifications, ORIGINAL_NOTIFICATION_KINDS, name: "agent_notifications_valid_kind"
    add_check_constraint :agent_notifications, NOTIFICATION_KINDS, name: "agent_notifications_valid_kind"
    add_check_constraint :agent_notifications, "(kind = 'conversation_mentioned') = (timeline_entry_id IS NOT NULL)",
      name: "agent_notifications_valid_timeline_link"
  end
end
