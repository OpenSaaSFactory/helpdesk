class AgentSession < ApplicationRecord
  include SessionToken

  TTL = 8.hours

  belongs_to :user

  def self.issue!(user:)
    issue_token!(user: user, expires_in: TTL)
  end
end
