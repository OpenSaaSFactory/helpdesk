class AddConversationTagsAndSearch < ActiveRecord::Migration[8.1]
  def change
    enable_extension "pg_trgm"

    create_table :conversation_tags, id: :uuid do |t|
      t.references :workspace, null: false, type: :uuid, index: false, foreign_key: { on_delete: :cascade }
      t.string :name, null: false, limit: 64
      t.string :normalized_name, null: false
      t.datetime :archived_at
      t.timestamps
      t.index [:workspace_id, :id], unique: true
      t.index [:workspace_id, :normalized_name], unique: true
    end

    create_table :conversation_tag_links, id: false do |t|
      t.uuid :workspace_id, null: false
      t.uuid :conversation_id, null: false
      t.uuid :conversation_tag_id, null: false

      t.index [:conversation_id, :conversation_tag_id], unique: true, name: "index_conversation_tag_links_pair"
      t.index [:workspace_id, :conversation_tag_id, :conversation_id], name: "index_conversation_tag_links_filter"
    end
    add_foreign_key :conversation_tag_links, :conversations,
      column: [:workspace_id, :conversation_id], primary_key: [:workspace_id, :id], on_delete: :cascade
    add_foreign_key :conversation_tag_links, :conversation_tags,
      column: [:workspace_id, :conversation_tag_id], primary_key: [:workspace_id, :id], on_delete: :cascade

    add_index :messages, "lower(normalize(body)) gin_trgm_ops", using: :gin, name: "index_messages_on_searchable_body"
    add_index :contacts, "lower(normalize(name)) gin_trgm_ops", using: :gin, name: "index_contacts_on_searchable_name"

    change_column_null :outbox_events, :conversation_id, true
    add_foreign_key :outbox_events, :workspaces, on_delete: :cascade
    add_check_constraint :outbox_events,
      "(event_type LIKE 'workspace.%' AND conversation_id IS NULL AND message_id IS NULL) OR " \
      "(event_type NOT LIKE 'workspace.%' AND conversation_id IS NOT NULL)", name: "outbox_events_valid_scope"
    reversible do |direction|
      direction.down { execute "DELETE FROM outbox_events WHERE conversation_id IS NULL" }
    end
  end
end
