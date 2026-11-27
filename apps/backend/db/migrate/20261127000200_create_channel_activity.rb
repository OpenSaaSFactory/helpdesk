class CreateChannelActivity < ActiveRecord::Migration[8.1]
  def change
    create_table :channel_actions, id: :uuid do |table|
      table.references :workspace, type: :uuid, null: false, foreign_key: true, index: false
      table.references :initiator, type: :uuid, null: false, foreign_key: { to_table: :users }
      table.uuid :request_id, null: false
      table.string :kind, null: false
      table.string :destination, null: false
      table.text :body
      table.string :status, null: false, default: "dispatching"
      table.string :provider_id
      table.timestamps
      table.index [:workspace_id, :request_id], unique: true
      table.index [:workspace_id, :created_at, :id]
      table.check_constraint "kind IN ('sms', 'call')", name: "channel_actions_valid_kind"
      table.check_constraint "status IN ('dispatching', 'accepted', 'rejected', 'unknown')", name: "channel_actions_valid_status"
    end

    create_table :channel_events, id: :uuid do |table|
      table.references :workspace, type: :uuid, null: false, foreign_key: true, index: false
      table.string :event_id, null: false
      table.datetime :occurred_at, null: false
      table.jsonb :payload, null: false
      table.timestamps
      table.index [:workspace_id, :event_id], unique: true
      table.index [:workspace_id, :created_at, :id]
    end
  end
end
