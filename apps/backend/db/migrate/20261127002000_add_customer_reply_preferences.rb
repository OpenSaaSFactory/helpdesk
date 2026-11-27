class AddCustomerReplyPreferences < ActiveRecord::Migration[8.1]
  def change
    add_column :inboxes, :customer_reply_notifications_enabled, :boolean, default: false, null: false
    add_column :inboxes, :customer_reply_return_url, :string, limit: 2048

    create_table :customer_reply_preferences, id: :uuid do |table|
      table.uuid :workspace_id, null: false
      table.uuid :inbox_id, null: false
      table.uuid :contact_id, null: false
      table.uuid :conversation_id, null: false
      table.text :email_ciphertext
      table.string :email_digest, limit: 64
      table.datetime :enabled_at
      table.datetime :revoked_at
      table.bigint :generation, default: 0, null: false
      table.bigint :enabled_after_position, default: 0, null: false
      table.timestamps

      table.index :conversation_id, unique: true
      table.check_constraint "generation >= 0 AND enabled_after_position >= 0", name: "reply_preferences_positions_valid"
      table.check_constraint "(email_ciphertext IS NULL) = (email_digest IS NULL)", name: "reply_preferences_email_pair"
      table.check_constraint "enabled_at IS NULL OR revoked_at IS NOT NULL OR email_ciphertext IS NOT NULL",
        name: "reply_preferences_enabled_email_present"
    end
    add_foreign_key :customer_reply_preferences, :conversations,
      column: [:workspace_id, :inbox_id, :contact_id, :conversation_id],
      primary_key: [:workspace_id, :inbox_id, :contact_id, :id], on_delete: :cascade,
      name: "fk_reply_preferences_conversation_scope"

    create_table :customer_email_challenges, id: :uuid do |table|
      table.references :customer_reply_preference, type: :uuid, null: false, index: false,
        foreign_key: { on_delete: :cascade }
      table.bigint :generation, null: false
      table.string :purpose, null: false
      table.uuid :subject, null: false
      table.text :email_ciphertext
      table.string :email_digest, limit: 64, null: false
      table.text :code_ciphertext
      table.string :code_digest, limit: 64, null: false
      table.datetime :expires_at, null: false
      table.datetime :used_at
      table.datetime :invalidated_at
      table.integer :attempts, default: 0, null: false
      table.string :delivery_status, default: "pending", null: false
      table.integer :send_attempts, default: 0, null: false
      table.datetime :next_attempt_at, null: false
      table.timestamps

      table.index [:customer_reply_preference_id, :purpose, :subject, :created_at], name: "index_reply_challenges_subject"
      table.index [:next_attempt_at, :id], where: "delivery_status = 'pending'", name: "index_reply_challenges_due"
      table.index :expires_at
      table.check_constraint "purpose IN ('consent', 'return') AND generation >= 0 AND attempts BETWEEN 0 AND 5 AND send_attempts >= 0",
        name: "reply_challenges_scope_valid"
      table.check_constraint "delivery_status IN ('pending', 'sending', 'accepted', 'failed', 'unknown')",
        name: "reply_challenges_delivery_status_valid"
    end

    create_table :customer_email_rate_limits do |table|
      table.string :key_digest, limit: 64, null: false
      table.datetime :window_start, null: false
      table.integer :count, default: 0, null: false

      table.index [:key_digest, :window_start], unique: true, name: "index_customer_email_rate_limits_key"
      table.index :window_start
      table.check_constraint "count >= 0", name: "customer_email_rate_limits_count_valid"
    end
  end
end
