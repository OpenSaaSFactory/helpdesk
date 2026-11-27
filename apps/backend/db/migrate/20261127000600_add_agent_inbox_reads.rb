class AddAgentInboxReads < ActiveRecord::Migration[8.1]
  def change
    add_column :messages, :position, :bigint
    add_column :conversations, :last_customer_message_at, :datetime
    add_column :conversations, :last_customer_message_position, :bigint, null: false, default: 0
    add_column :conversations, :legacy_read_position, :bigint, null: false, default: 0

    reversible do |direction|
      direction.up { backfill_message_positions }
    end

    change_column_null :messages, :position, false
    add_check_constraint :messages, "position > 0", name: "messages_position_positive"
    add_index :messages, [:conversation_id, :position], unique: true
    add_index :messages, [:conversation_id, :position], where: "sender_type = 'visitor'",
      name: "index_messages_on_conversation_and_customer_position"
    add_check_constraint :conversations,
      "legacy_read_position >= 0 AND last_customer_message_position >= legacy_read_position AND " \
      "((last_customer_message_position = 0) = (last_customer_message_at IS NULL))",
      name: "conversations_customer_message_positions_valid"
    add_index :conversations, "workspace_id, COALESCE(last_customer_message_at, created_at), id",
      name: "index_conversations_on_workspace_and_customer_activity"

    create_table :conversation_reads, id: :uuid do |table|
      table.uuid :workspace_id, null: false
      table.uuid :conversation_id, null: false
      table.uuid :user_id, null: false
      table.bigint :last_read_position, null: false
      table.timestamps
      table.index [:workspace_id, :user_id, :conversation_id], unique: true,
        name: "index_conversation_reads_on_agent_conversation"
      table.index [:conversation_id, :last_read_position], name: "index_conversation_reads_on_message_position"
    end

    add_foreign_key :conversation_reads, :conversations, column: [:workspace_id, :conversation_id],
      primary_key: [:workspace_id, :id], on_delete: :cascade
    add_foreign_key :conversation_reads, :memberships, column: [:workspace_id, :user_id],
      primary_key: [:workspace_id, :user_id], on_delete: :cascade
    add_foreign_key :conversation_reads, :messages, column: [:conversation_id, :last_read_position],
      primary_key: [:conversation_id, :position]
  end

  private

  def backfill_message_positions
    execute <<~SQL
      UPDATE messages
      SET position = historical.position
      FROM (
        SELECT id, ROW_NUMBER() OVER (PARTITION BY conversation_id ORDER BY created_at, id) AS position
        FROM messages
      ) AS historical
      WHERE messages.id = historical.id
    SQL
    execute <<~SQL
      UPDATE conversations
      SET last_customer_message_at = historical.created_at, last_customer_message_position = historical.position,
          legacy_read_position = historical.position
      FROM (
        SELECT DISTINCT ON (conversation_id) conversation_id, created_at, position
        FROM messages
        WHERE sender_type = 'visitor'
        ORDER BY conversation_id, position DESC
      ) AS historical
      WHERE conversations.id = historical.conversation_id
    SQL
  end
end
