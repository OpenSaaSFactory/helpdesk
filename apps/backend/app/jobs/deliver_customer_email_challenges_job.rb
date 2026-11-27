class DeliverCustomerEmailChallengesJob
  include Sidekiq::Job

  sidekiq_options queue: :outbox, retry: false

  Attempt = Data.define(:id, :number, :email, :code)
  BATCH_SIZE = 10
  MAX_SEND_ATTEMPTS = 3

  def perform
    CustomerEmailChallenge.stale_sends.update_all(delivery_status: "unknown", code_ciphertext: nil)
    CustomerEmailChallenge.expired_secrets.update_all(email_ciphertext: nil, code_ciphertext: nil)
    return unless CustomerReplyMailer.configuration

    CustomerEmailChallenge.due.order(:next_attempt_at, :id).limit(BATCH_SIZE).pluck(:id).each do |id|
      attempt = claim(id)
      next unless attempt

      finish(attempt, send_code(attempt))
    end
  end

  private

  def claim(id)
    original = CustomerEmailChallenge.find_by(id: id)
    return unless original

    original.customer_reply_preference.conversation.with_lock do
      preference = CustomerReplyPreference.lock.find(original.customer_reply_preference_id)
      challenge = CustomerEmailChallenge.due.lock.find_by(id: id)
      next unless challenge

      if preference.generation != challenge.generation || !preference.configured_inbox? ||
          (challenge.purpose == "return" && !preference.enabled?)
        challenge.update!(delivery_status: "failed", invalidated_at: Time.current, email_ciphertext: nil, code_ciphertext: nil)
        next
      end

      email, code = challenge.email, challenge.code
      challenge.update!(delivery_status: "sending", send_attempts: challenge.send_attempts + 1)
      Attempt.new(id: challenge.id, number: challenge.send_attempts, email: email, code: code)
    end
  rescue ActiveRecord::RecordNotFound
    nil
  rescue ActiveSupport::MessageEncryptor::InvalidMessage
    CustomerEmailChallenge.due.where(id: id).update_all(
      delivery_status: "failed", invalidated_at: Time.current, email_ciphertext: nil, code_ciphertext: nil
    )
    nil
  end

  def send_code(attempt)
    CustomerReplyMailer.send_code(email: attempt.email, code: attempt.code)
  rescue StandardError => error
    Rails.logger.warn("Customer email challenge transport failed (#{error.class})")
    :unknown
  end

  def finish(attempt, result)
    record = CustomerEmailChallenge.find_by(id: attempt.id)
    return unless record

    record.with_lock do
      next unless record.delivery_status == "sending" && record.send_attempts == attempt.number

      retry_at = Time.current + (15 * (2**(attempt.number - 1))).seconds
      if result == :retryable && attempt.number < MAX_SEND_ATTEMPTS && retry_at < record.expires_at &&
          record.invalidated_at.nil?
        record.update!(delivery_status: "pending", next_attempt_at: retry_at)
      else
        status = { accepted: "accepted", retryable: "failed", failed: "failed" }.fetch(result, "unknown")
        privacy = { code_ciphertext: nil }
        privacy[:email_ciphertext] = nil if status == "failed"
        record.update!(delivery_status: status, **privacy)
      end
    end
  end
end
