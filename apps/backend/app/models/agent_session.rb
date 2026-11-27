class AgentSession < ApplicationRecord
  include SessionToken

  TTL = 8.hours

  belongs_to :user

  def self.issue!(user:)
    issue_token!(user: user, expires_in: TTL)
  end

  def self.for_sign_out(token)
    find_by(token_digest: digest(token)) if valid_token?(token)
  end

  def sign_out!
    with_lock do
      now = Time.current
      update!(expires_at: now) if expires_at > now
      AgentPushSubscription.where(agent_session_id: id, revoked_at: nil).update_all(revoked_at: now, updated_at: now)
    end
  end
end
