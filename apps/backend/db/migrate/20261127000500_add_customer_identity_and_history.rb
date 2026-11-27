class AddCustomerIdentityAndHistory < ActiveRecord::Migration[8.1]
  def change
    create_table :identity_sources, id: :uuid do |table|
      table.references :workspace, type: :uuid, null: false, foreign_key: true, index: false
      table.string :name, limit: 120, null: false
      table.text :signing_key_ciphertext, null: false
      table.integer :key_version, default: 1, null: false
      table.timestamps

      table.index [:workspace_id, :id], unique: true
      table.check_constraint "key_version >= 1", name: "identity_sources_key_version_positive"
    end

    create_table :contacts, id: :uuid do |table|
      table.references :workspace, type: :uuid, null: false, foreign_key: true, index: false
      table.uuid :identity_source_id
      table.string :external_member_id, limit: 255
      table.string :name, limit: 120
      table.string :email, limit: 254
      table.string :phone, limit: 80
      table.timestamps

      table.index [:workspace_id, :id], unique: true
      table.index [:workspace_id, :identity_source_id, :external_member_id], unique: true,
        name: "index_contacts_workspace_identity"
      table.check_constraint "(identity_source_id IS NULL) = (external_member_id IS NULL)",
        name: "contacts_identity_pair"
    end

    add_column :inboxes, :identity_source_id, :uuid
    add_column :visitor_sessions, :contact_id, :uuid
    add_column :visitor_sessions, :current_conversation_id, :uuid
    add_column :visitor_sessions, :revoked_at, :datetime
    add_column :conversations, :contact_id, :uuid
    add_column :conversations, :previous_conversation_id, :uuid

    reversible do |direction|
      direction.up { backfill_legacy_contacts }
    end

    change_column_null :conversations, :contact_id, false
    change_column_null :conversations, :visitor_session_id, true

    add_index :visitor_sessions, [:workspace_id, :inbox_id, :contact_id, :id], unique: true,
      name: "index_visitor_sessions_customer_scope"
    add_index :visitor_sessions, [:workspace_id, :contact_id], name: "index_visitor_sessions_contact"
    add_index :conversations, [:workspace_id, :inbox_id, :contact_id, :id], unique: true,
      name: "index_conversations_customer_scope"
    add_index :conversations, [:workspace_id, :contact_id, :updated_at, :id],
      name: "index_conversations_customer_history"
    add_index :conversations, [:workspace_id, :inbox_id, :contact_id, :status, :updated_at, :id],
      name: "index_conversations_customer_current"
    add_index :conversations, :previous_conversation_id, unique: true

    add_check_constraint :visitor_sessions, "current_conversation_id IS NULL OR contact_id IS NOT NULL",
      name: "visitor_sessions_current_requires_contact"
    add_foreign_key :contacts, :identity_sources, column: [:workspace_id, :identity_source_id], primary_key: [:workspace_id, :id]
    add_foreign_key :inboxes, :identity_sources, column: [:workspace_id, :identity_source_id], primary_key: [:workspace_id, :id]
    add_foreign_key :visitor_sessions, :contacts, column: [:workspace_id, :contact_id], primary_key: [:workspace_id, :id]
    add_foreign_key :conversations, :contacts, column: [:workspace_id, :contact_id], primary_key: [:workspace_id, :id]
    add_foreign_key :conversations, :visitor_sessions,
      column: [:workspace_id, :inbox_id, :contact_id, :visitor_session_id],
      primary_key: [:workspace_id, :inbox_id, :contact_id, :id],
      name: "fk_conversations_origin_customer_scope"
    add_foreign_key :visitor_sessions, :conversations,
      column: [:workspace_id, :inbox_id, :contact_id, :current_conversation_id],
      primary_key: [:workspace_id, :inbox_id, :contact_id, :id],
      name: "fk_visitor_sessions_current_customer_scope"
    add_foreign_key :conversations, :conversations,
      column: [:workspace_id, :inbox_id, :contact_id, :previous_conversation_id],
      primary_key: [:workspace_id, :inbox_id, :contact_id, :id],
      name: "fk_conversations_previous_customer_scope"
  end

  private

  def backfill_legacy_contacts
    # Seed one stable customer ID per anonymous session that already has a conversation.
    execute <<~SQL
      INSERT INTO contacts (id, workspace_id, created_at, updated_at)
      SELECT sessions.id, sessions.workspace_id, sessions.created_at, sessions.updated_at
      FROM visitor_sessions AS sessions
      INNER JOIN conversations ON conversations.visitor_session_id = sessions.id
      WHERE sessions.contact_id IS NULL
      ON CONFLICT (id) DO NOTHING
    SQL
    execute <<~SQL
      UPDATE visitor_sessions AS sessions
      SET contact_id = sessions.id
      WHERE sessions.contact_id IS NULL
        AND EXISTS (
          SELECT 1 FROM conversations
          WHERE conversations.visitor_session_id = sessions.id
        )
    SQL
    execute <<~SQL
      UPDATE conversations
      SET contact_id = sessions.contact_id
      FROM visitor_sessions AS sessions
      WHERE conversations.visitor_session_id = sessions.id AND conversations.contact_id IS NULL
    SQL
  end
end
