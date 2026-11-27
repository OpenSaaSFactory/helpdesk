class CustomerEmailChallenge < ApplicationRecord
  TTL = 10.minutes
  SEND_UNCERTAINTY_TIMEOUT = 2.minutes
  MAX_ATTEMPTS = 5
  PURPOSES = %w[consent return].freeze
  UUID = /\A[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\z/i

  belongs_to :customer_reply_preference

  scope :pending_verification, -> { where(used_at: nil, invalidated_at: nil) }
  scope :due, -> { pending_verification.where(delivery_status: "pending").where("next_attempt_at <= ? AND expires_at > ?", Time.current, Time.current) }
  scope :expired_secrets, -> { where("expires_at <= ?", Time.current).where("email_ciphertext IS NOT NULL OR code_ciphertext IS NOT NULL") }
  scope :stale_sends, -> { where(delivery_status: "sending").where("updated_at <= ?", SEND_UNCERTAINTY_TIMEOUT.ago) }

  def self.work_pending
    cleanup = expired_secrets.or(stale_sends)
    CustomerReplyMailer.configuration ? cleanup.or(due) : cleanup
  end

  def self.issue!(preference:, email:, purpose:, subject:)
    raise ArgumentError unless PURPOSES.include?(purpose) && UUID.match?(subject.to_s)

    # Invalidate every older consent attempt, including one from another tab.
    previous = preference.customer_email_challenges.pending_verification.where(purpose: purpose)
    previous = previous.where(subject: subject) if purpose == "return"
    previous.update_all(invalidated_at: Time.current, email_ciphertext: nil, code_ciphertext: nil)
    id = SecureRandom.uuid
    code = format("%06d", SecureRandom.random_number(1_000_000))
    now = Time.current
    preference.customer_email_challenges.create!(
      id: id, purpose: purpose, subject: subject, generation: preference.generation,
      email_ciphertext: CustomerReplySecrets.encrypt(email, purpose: "challenge-email"),
      email_digest: CustomerReplyPreference.email_digest(email),
      code_ciphertext: CustomerReplySecrets.encrypt(code, purpose: "challenge-code"), code_digest: code_digest(id, code),
      expires_at: now + TTL, next_attempt_at: now
    )
  end

  def self.verify(preference:, purpose:, subject:, code:, challenge_id: nil, email: nil)
    return if challenge_id && !UUID.match?(challenge_id.to_s)

    scope = preference.customer_email_challenges.pending_verification.where(
      purpose: purpose, subject: subject, generation: preference.generation
    )
    scope = scope.where(id: challenge_id) if challenge_id
    challenge = scope.order(created_at: :desc, id: :desc).lock.first
    return unless challenge && challenge.expires_at > Time.current && challenge.attempts < MAX_ATTEMPTS
    return unless %w[sending accepted unknown].include?(challenge.delivery_status)
    return if email && challenge.email_digest != CustomerReplyPreference.email_digest(email)

    unless code.is_a?(String) && code.ascii_only? && /\A[0-9]{6}\z/.match?(code) &&
        ActiveSupport::SecurityUtils.secure_compare(challenge.code_digest, code_digest(challenge.id, code))
      challenge.update!(attempts: challenge.attempts + 1)
      return
    end

    result = yield challenge
    challenge.update!(used_at: Time.current, email_ciphertext: nil, code_ciphertext: nil)
    result
  end

  def email
    CustomerReplySecrets.decrypt(email_ciphertext, purpose: "challenge-email")
  end

  def code
    CustomerReplySecrets.decrypt(code_ciphertext, purpose: "challenge-code")
  end

  def self.code_digest(id, code)
    CustomerReplySecrets.digest("#{id}/#{code}", purpose: "code")
  end
  private_class_method :code_digest
end
