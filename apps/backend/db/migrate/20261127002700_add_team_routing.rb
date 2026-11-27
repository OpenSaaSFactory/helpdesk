class AddTeamRouting < ActiveRecord::Migration[8.1]
  PREVIOUS_KINDS = "kind IN ('conversation_started', 'conversation_reopened', 'customer_message', 'conversation_assigned', 'conversation_mentioned')"
  ROUTING_KINDS = "kind IN ('conversation_started', 'conversation_reopened', 'customer_message', 'conversation_assigned', 'conversation_mentioned', 'conversation_routed', 'conversation_unsnoozed')"

  def change
    create_table :teams, id: :uuid do |t|
      t.references :workspace, type: :uuid, null: false, foreign_key: true, index: false
      t.string :name, null: false, limit: 120
      t.boolean :auto_assign, null: false, default: false
      t.datetime :archived_at
      t.timestamps
      t.index [:workspace_id, :id], unique: true
      t.index "workspace_id, lower(name)", unique: true, where: "archived_at IS NULL", name: "index_active_teams_on_workspace_and_name"
    end

    create_table :team_memberships, id: :uuid do |t|
      t.uuid :workspace_id, null: false
      t.uuid :team_id, null: false
      t.uuid :membership_id, null: false
      t.boolean :auto_assign, null: false, default: true
      t.timestamps
      t.index [:team_id, :membership_id], unique: true
      t.index [:workspace_id, :membership_id]
    end
    add_foreign_key :team_memberships, :teams, column: [:workspace_id, :team_id], primary_key: [:workspace_id, :id], on_delete: :cascade
    add_foreign_key :team_memberships, :memberships, column: [:workspace_id, :membership_id], primary_key: [:workspace_id, :id], on_delete: :cascade

    add_column :memberships, :routing_capacity, :integer, null: false, default: 5
    add_column :memberships, :last_auto_assigned_at, :datetime
    add_check_constraint :memberships, "routing_capacity BETWEEN 0 AND 100", name: "memberships_valid_routing_capacity"

    add_column :inboxes, :default_team_id, :uuid
    add_column :inboxes, :business_hours_enabled, :boolean, null: false, default: false
    add_column :inboxes, :business_hours_timezone, :string
    add_column :inboxes, :business_hours_schedule, :jsonb, null: false, default: {}
    add_index :inboxes, [:workspace_id, :default_team_id], where: "default_team_id IS NOT NULL"
    add_foreign_key :inboxes, :teams, column: [:workspace_id, :default_team_id], primary_key: [:workspace_id, :id]
    add_check_constraint :inboxes, "NOT business_hours_enabled OR business_hours_timezone IS NOT NULL", name: "inboxes_enabled_business_hours_timezone"

    add_column :conversations, :team_id, :uuid
    add_column :conversations, :team_entered_at, :datetime
    add_column :conversations, :snoozed_until, :datetime
    add_column :conversations, :snooze_reservation_id, :uuid
    add_foreign_key :conversations, :teams, column: [:workspace_id, :team_id], primary_key: [:workspace_id, :id]
    add_index :conversations, [:workspace_id, :team_id, :team_entered_at, :id],
      where: "status = 'open' AND assignee_id IS NULL AND snoozed_until IS NULL AND team_id IS NOT NULL", name: "index_conversations_automatic_routing_queue"
    add_index :conversations, [:snoozed_until, :id], where: "snoozed_until IS NOT NULL", name: "index_conversations_due_snoozes"
    add_index :conversations, [:workspace_id, :team_id], where: "team_id IS NOT NULL", name: "index_conversations_team_queue"
    add_check_constraint :conversations, "(team_id IS NULL) = (team_entered_at IS NULL)", name: "conversations_valid_team_entry"
    add_check_constraint :conversations,
      "(snoozed_until IS NULL AND snooze_reservation_id IS NULL) OR (status = 'open' AND snoozed_until IS NOT NULL AND snooze_reservation_id IS NOT NULL)",
      name: "conversations_valid_snooze"

    change_column_null :conversation_timeline_entries, :author_user_id, true
    add_check_constraint :conversation_timeline_entries, "kind <> 'internal_note' OR author_user_id IS NOT NULL",
      name: "conversation_timeline_notes_require_author"

    remove_check_constraint :agent_notifications, PREVIOUS_KINDS, name: "agent_notifications_valid_kind"
    add_check_constraint :agent_notifications, ROUTING_KINDS, name: "agent_notifications_valid_kind"
  end
end
