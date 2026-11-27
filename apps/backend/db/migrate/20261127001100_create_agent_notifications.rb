class CreateAgentNotifications < ActiveRecord::Migration[8.1]
  def change
    add_index :memberships, [:workspace_id, :id], unique: true

    create_table :agent_notifications, id: :uuid, default: -> { "gen_random_uuid()" } do |t|
      t.uuid :workspace_id, null: false
      t.uuid :conversation_id, null: false
      t.uuid :membership_id, null: false
      t.references :outbox_event, type: :uuid, null: false, index: false, foreign_key: { on_delete: :cascade }
      t.string :kind, null: false
      t.datetime :read_at
      t.timestamps

      t.index [:outbox_event_id, :membership_id], unique: true
      t.index [:workspace_id, :membership_id, :created_at, :id], name: "index_agent_notifications_inbox"
      t.index [:workspace_id, :membership_id], where: "read_at IS NULL", name: "index_agent_notifications_unread"
      t.check_constraint "kind IN ('conversation_started', 'conversation_reopened', 'customer_message', 'conversation_assigned')",
        name: "agent_notifications_valid_kind"
    end
    add_foreign_key :agent_notifications, :memberships,
      column: [:workspace_id, :membership_id], primary_key: [:workspace_id, :id], on_delete: :cascade
    add_foreign_key :agent_notifications, :conversations,
      column: [:workspace_id, :conversation_id], primary_key: [:workspace_id, :id], on_delete: :cascade

    create_table :agent_push_subscriptions, id: :uuid, default: -> { "gen_random_uuid()" } do |t|
      t.references :agent_session, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      t.text :endpoint, null: false
      t.string :endpoint_digest, limit: 64, null: false
      t.string :p256dh, limit: 88, null: false
      t.string :push_auth, limit: 24, null: false
      t.datetime :expires_at
      t.datetime :revoked_at
      t.timestamps

      t.index :endpoint_digest, unique: true
    end

    create_table :agent_push_deliveries, id: :uuid, default: -> { "gen_random_uuid()" } do |t|
      t.references :agent_notification, type: :uuid, null: false, index: false, foreign_key: { on_delete: :cascade }
      t.references :agent_push_subscription, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      t.string :status, default: "pending", null: false
      t.integer :attempts, default: 0, null: false
      t.datetime :next_attempt_at, null: false
      t.datetime :sent_at
      t.timestamps

      t.index [:agent_notification_id, :agent_push_subscription_id], unique: true, name: "index_agent_push_deliveries_identity"
      t.index [:next_attempt_at, :id], where: "status = 'pending'", name: "index_agent_push_deliveries_due"
      t.check_constraint "status IN ('pending', 'delivered', 'skipped', 'failed')", name: "agent_push_deliveries_valid_status"
    end
  end
end
