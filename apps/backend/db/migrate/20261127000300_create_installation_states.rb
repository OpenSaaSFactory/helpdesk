class CreateInstallationStates < ActiveRecord::Migration[8.1]
  def change
    create_table :installation_states do |t|
      t.datetime :completed_at, precision: 6
      t.check_constraint "id = 1", name: "installation_states_singleton"
    end

    reversible do |direction|
      direction.up do
        execute <<~SQL
          INSERT INTO installation_states (id, completed_at)
          SELECT 1, CURRENT_TIMESTAMP
          WHERE EXISTS (SELECT 1 FROM users) OR EXISTS (SELECT 1 FROM workspaces)
        SQL
      end
    end
  end
end
