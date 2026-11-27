class AgentPushSubscription < ApplicationRecord
  EnrollmentConflict = Class.new(StandardError)
  SignedOut = Class.new(StandardError)

  belongs_to :agent_session

  scope :active, -> { where(revoked_at: nil).where("agent_push_subscriptions.expires_at IS NULL OR agent_push_subscriptions.expires_at > ?", Time.current) }

  def self.enroll!(session, attributes)
    session.with_lock do
      raise SignedOut if session.expires_at <= Time.current

      digest = Digest::SHA256.hexdigest(attributes.fetch(:endpoint))
      subscription = create_or_find_by!(endpoint_digest: digest) do |record|
        record.assign_attributes(attributes.merge(agent_session: session))
      end
      created = subscription.previously_new_record?
      unless created
        subscription.with_lock do
          owner = subscription.agent_session
          if subscription.active? && owner.user_id != session.user_id && owner.expires_at > Time.current
            raise EnrollmentConflict
          end

          subscription.update!(attributes.merge(agent_session: session, revoked_at: nil))
        end
      end
      [subscription, created]
    end
  end

  def active?
    revoked_at.nil? && (expires_at.nil? || expires_at > Time.current)
  end

  def revoke!
    update!(revoked_at: Time.current) unless revoked_at
  end
end
