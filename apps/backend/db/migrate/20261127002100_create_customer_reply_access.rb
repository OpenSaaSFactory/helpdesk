class CreateCustomerReplyAccess < ActiveRecord::Migration[8.1]
  def change
    create_table :customer_reply_accesses, id: :uuid do |table|
      table.references :customer_reply_preference, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      table.uuid :delivery_id, null: false
      table.bigint :generation, null: false
      table.datetime :expires_at, null: false
      table.timestamps

      table.index :delivery_id, unique: true
      table.check_constraint "generation >= 0", name: "customer_reply_access_generation_nonnegative"
    end

    create_table :customer_reply_sessions, id: :uuid do |table|
      table.references :customer_reply_access, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      table.string :token_digest, limit: 64, null: false
      table.datetime :expires_at, null: false
      table.timestamps

      table.index :token_digest, unique: true
    end
  end
end
