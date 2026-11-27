class TeamMembership < ApplicationRecord
  belongs_to :workspace
  belongs_to :team
  belongs_to :membership
end
