class CreateVisitorMessaging < ActiveRecord::Migration[8.1]
  def change
    create_table :workspaces, id: :uuid do |table|
      table.string :name, null: false
      table.timestamps
    end

    create_table :users, id: :uuid do |table|
      table.string :email, null: false
      table.string :password_digest, null: false
      table.timestamps
      table.index :email, unique: true
    end

    create_table :memberships, id: :uuid do |table|
      table.references :workspace, type: :uuid, null: false, foreign_key: true, index: false
      table.references :user, type: :uuid, null: false, foreign_key: true
      table.string :role, null: false, default: "agent"
      table.timestamps
      table.index [:workspace_id, :user_id], unique: true
      table.check_constraint "role IN ('admin', 'agent')", name: "memberships_valid_role"
    end

    create_table :agent_sessions, id: :uuid do |table|
      table.references :user, type: :uuid, null: false, foreign_key: true
      table.string :token_digest, limit: 64, null: false
      table.datetime :expires_at, null: false
      table.timestamps
      table.index :token_digest, unique: true
    end

    create_table :inboxes, id: :uuid do |table|
      table.references :workspace, type: :uuid, null: false, foreign_key: true, index: false
      table.string :name, null: false
      table.timestamps
      table.index [:workspace_id, :id], unique: true
    end

    create_table :visitor_sessions, id: :uuid do |table|
      table.uuid :workspace_id, null: false
      table.uuid :inbox_id, null: false
      table.string :token_digest, limit: 64, null: false
      table.datetime :expires_at, null: false
      table.timestamps
      table.index [:workspace_id, :inbox_id, :id], unique: true
      table.index :token_digest, unique: true
    end

    create_table :conversations, id: :uuid do |table|
      table.uuid :workspace_id, null: false
      table.uuid :inbox_id, null: false
      table.uuid :visitor_session_id, null: false
      table.timestamps
      table.index [:workspace_id, :id], unique: true
      table.index [:workspace_id, :created_at, :id]
      table.index :visitor_session_id, unique: true
    end

    create_table :messages, id: :uuid do |table|
      table.uuid :workspace_id, null: false
      table.uuid :conversation_id, null: false
      table.uuid :client_message_id, null: false
      table.string :sender_type, null: false
      table.text :body, null: false
      table.timestamps
      table.index [:workspace_id, :id], unique: true
      table.index [:conversation_id, :client_message_id], unique: true
      table.index [:conversation_id, :created_at, :id]
      table.check_constraint "sender_type = 'visitor'", name: "messages_valid_sender_type"
      table.check_constraint "char_length(body) BETWEEN 1 AND 4000", name: "messages_valid_body_length"
    end

    create_table :outbox_events, id: :uuid do |table|
      table.uuid :workspace_id, null: false
      table.uuid :message_id, null: false
      table.string :event_type, null: false
      table.jsonb :payload, null: false
      table.datetime :published_at
      table.timestamps
      table.index [:message_id, :event_type], unique: true
      table.index [:created_at, :id], where: "published_at IS NULL", name: "index_outbox_events_pending"
    end

    add_foreign_key :visitor_sessions, :inboxes,
      column: [:workspace_id, :inbox_id], primary_key: [:workspace_id, :id]
    add_foreign_key :conversations, :visitor_sessions,
      column: [:workspace_id, :inbox_id, :visitor_session_id], primary_key: [:workspace_id, :inbox_id, :id]
    add_foreign_key :messages, :conversations,
      column: [:workspace_id, :conversation_id], primary_key: [:workspace_id, :id]
    add_foreign_key :outbox_events, :messages,
      column: [:workspace_id, :message_id], primary_key: [:workspace_id, :id]
  end
end
