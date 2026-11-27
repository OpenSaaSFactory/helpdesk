class InstallationState < ApplicationRecord
  SINGLETON_ID = 1

  def self.completed?
    where(id: SINGLETON_ID).where.not(completed_at: nil).exists? || User.exists? || Workspace.exists?
  end
end
