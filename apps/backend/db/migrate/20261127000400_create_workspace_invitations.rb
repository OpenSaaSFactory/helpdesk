class CreateWorkspaceInvitations < ActiveRecord::Migration[8.1]
  def change
    create_table :workspace_invitations, id: :uuid do |table|
      table.references :workspace, type: :uuid, null: false, foreign_key: true, index: false
      table.string :email, limit: 254, null: false
      table.string :role, default: "agent", null: false
      table.string :token_digest, limit: 64, null: false
      table.datetime :expires_at, null: false
      table.datetime :accepted_at
      table.datetime :revoked_at
      table.timestamps

      table.index :token_digest, unique: true
      table.index [:workspace_id, :email], name: "index_workspace_invitations_on_workspace_and_email"
      table.check_constraint "role IN ('admin', 'agent')", name: "workspace_invitations_valid_role"
      table.check_constraint "accepted_at IS NULL OR revoked_at IS NULL", name: "workspace_invitations_terminal_state"
    end
  end
end
