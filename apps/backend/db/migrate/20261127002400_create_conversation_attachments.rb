class CreateConversationAttachments < ActiveRecord::Migration[8.1]
  def change
    add_index :conversations, [:workspace_id, :inbox_id, :id], unique: true, name: "index_conversations_on_attachment_scope"
    add_column :messages, :attachment_count, :integer, limit: 2, null: false, default: 0
    remove_check_constraint :messages, "char_length(body) >= 1 AND char_length(body) <= 4000", name: "messages_valid_body_length"
    add_check_constraint :messages, <<~SQL.squish, name: "messages_valid_body_length"
      char_length(body) <= 4000 AND (char_length(body) >= 1 OR attachment_count >= 1)
    SQL
    add_check_constraint :messages, "attachment_count BETWEEN 0 AND 5", name: "messages_valid_attachment_count"

    create_table :conversation_attachments, id: :uuid do |t|
      t.uuid :workspace_id, null: false
      t.uuid :inbox_id, null: false
      t.uuid :conversation_id
      t.uuid :message_id
      t.uuid :uploader_id, null: false
      t.uuid :client_upload_id, null: false
      t.string :uploader_type, null: false
      t.string :filename, null: false
      t.string :content_type, null: false
      t.string :checksum, null: false
      t.integer :byte_size, null: false
      t.integer :position, limit: 2
      t.string :state, null: false
      t.datetime :expires_at, null: false
      t.timestamps

      t.index [:workspace_id, :uploader_type, :uploader_id, :client_upload_id], unique: true,
        name: "index_attachments_on_upload_attempt"
      t.index [:workspace_id, :uploader_type, :uploader_id], where: "message_id IS NULL",
        name: "index_attachments_on_draft_owner"
      t.index :expires_at, where: "message_id IS NULL", name: "index_attachments_on_draft_expiry"
      t.index [:message_id, :position], unique: true, where: "message_id IS NOT NULL",
        name: "index_attachments_on_message_position"
      t.check_constraint "state IN ('uploading', 'ready', 'failed')", name: "attachments_valid_state"
      t.check_constraint "uploader_type IN ('agent', 'visitor', 'return')", name: "attachments_valid_uploader_type"
      t.check_constraint "byte_size BETWEEN 1 AND 10485760", name: "attachments_valid_byte_size"
      t.check_constraint <<~SQL.squish, name: "attachments_valid_link"
        (message_id IS NULL AND position IS NULL)
        OR (message_id IS NOT NULL AND conversation_id IS NOT NULL AND position IS NOT NULL
            AND position BETWEEN 1 AND 5 AND state = 'ready')
      SQL
    end

    add_foreign_key :conversation_attachments, :inboxes, column: [:workspace_id, :inbox_id], primary_key: [:workspace_id, :id], on_delete: :cascade
    add_foreign_key :conversation_attachments, :conversations, column: [:workspace_id, :inbox_id, :conversation_id],
      primary_key: [:workspace_id, :inbox_id, :id], on_delete: :cascade, name: "fk_attachments_conversation_scope"
    add_foreign_key :conversation_attachments, :messages, column: [:workspace_id, :conversation_id, :message_id],
      primary_key: [:workspace_id, :conversation_id, :id], on_delete: :cascade, name: "fk_attachments_message_scope"

    create_table :attachment_upload_limits do |t|
      t.string :bucket, null: false
      t.datetime :window_start, null: false
      t.integer :count, default: 0, null: false
      t.index [:bucket, :window_start], unique: true
      t.index :window_start
    end
  end
end
