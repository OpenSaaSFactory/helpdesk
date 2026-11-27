class Inbox < ApplicationRecord
  belongs_to :workspace
  belongs_to :identity_source, optional: true
  has_many :visitor_sessions
  has_many :conversations

  validates :name, presence: true

  def routing_json
    {
      default_team_id: default_team_id,
      business_hours: { enabled: business_hours_enabled?, timezone: business_hours_timezone, schedule: business_hours_schedule }
    }
  end
end
