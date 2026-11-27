class CreateCustomerReplyDeliveries < ActiveRecord::Migration[8.1]
  def change
    add_column :conversations, :customer_read_reply_position, :bigint, default: 0, null: false
    add_check_constraint :conversations, "customer_read_reply_position >= 0", name: "conversations_customer_read_reply_nonnegative"

    create_table :customer_reply_presences, id: :uuid do |table|
      table.references :conversation, type: :uuid, null: false, foreign_key: { on_delete: :cascade }, index: false
      table.references :visitor_session, type: :uuid, foreign_key: { on_delete: :cascade }
      table.references :customer_reply_session, type: :uuid, foreign_key: { on_delete: :cascade }
      table.uuid :tab_id, null: false
      table.bigint :sequence, null: false
      table.datetime :active_until
      table.timestamps

      table.index [:conversation_id, :tab_id], unique: true
      table.index [:conversation_id, :active_until], where: "active_until IS NOT NULL"
      table.index :updated_at
      table.check_constraint "sequence > 0", name: "customer_reply_presence_sequence_positive"
      table.check_constraint "num_nonnulls(visitor_session_id, customer_reply_session_id) = 1",
        name: "customer_reply_presence_one_session"
    end

    create_table :customer_reply_deliveries, id: :uuid do |table|
      table.references :customer_reply_preference, type: :uuid, null: false, index: false,
        foreign_key: { on_delete: :cascade }
      table.references :outbox_event, type: :uuid, null: false, foreign_key: { on_delete: :cascade }, index: { unique: true }
      table.bigint :generation, null: false
      table.bigint :first_reply_position, null: false
      table.bigint :latest_reply_position, null: false
      table.string :status, default: "pending", null: false
      table.integer :attempts, default: 0, null: false
      table.datetime :next_attempt_at, null: false
      table.datetime :sending_started_at
      table.datetime :accepted_at
      table.boolean :waiting_for_presence, default: false, null: false
      table.timestamps

      table.index [:customer_reply_preference_id, :generation, :first_reply_position], unique: true,
        name: "index_customer_reply_deliveries_on_unread_span"
      table.index :next_attempt_at, where: "status = 'pending'", name: "index_customer_reply_deliveries_pending"
      table.index :sending_started_at, where: "status = 'sending'", name: "index_customer_reply_deliveries_sending"
      table.check_constraint "status IN ('pending', 'excluded', 'sending', 'accepted', 'failed', 'unknown')",
        name: "customer_reply_deliveries_valid_status"
      table.check_constraint "first_reply_position > 0 AND latest_reply_position >= first_reply_position AND attempts >= 0",
        name: "customer_reply_deliveries_valid_progress"
    end
  end
end
