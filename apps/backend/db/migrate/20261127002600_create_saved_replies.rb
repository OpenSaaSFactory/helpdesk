class CreateSavedReplies < ActiveRecord::Migration[8.1]
  def change
    create_table :saved_replies, id: :uuid do |t|
      t.references :workspace, type: :uuid, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.string :name, limit: 120, null: false
      t.string :shortcut, limit: 64, null: false
      t.text :body, null: false
      t.datetime :archived_at
      t.integer :lock_version, default: 0, null: false
      t.timestamps

      t.index [:workspace_id, :shortcut], unique: true
      t.index [:workspace_id, :name, :id]
      t.check_constraint "shortcut ~ '^[a-z0-9_-]{1,64}$'", name: "saved_replies_valid_shortcut"
      t.check_constraint "char_length(body) BETWEEN 1 AND 4000", name: "saved_replies_valid_body_length"
    end
  end
end
