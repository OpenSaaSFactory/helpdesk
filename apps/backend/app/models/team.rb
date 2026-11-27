class Team < ApplicationRecord
  belongs_to :workspace
  has_many :team_memberships

  scope :active, -> { where(archived_at: nil) }

  validates :name, presence: true, length: { maximum: 120 }

  def active?
    archived_at.nil?
  end

  def includes_user?(user_id)
    team_memberships.joins(:membership).exists?(memberships: { user_id: user_id })
  end
end
