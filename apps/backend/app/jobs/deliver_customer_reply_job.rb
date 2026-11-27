class DeliverCustomerReplyJob
  include Sidekiq::Job

  BATCH_SIZE = 4

  sidekiq_options queue: :outbox, retry: false

  def perform
    CustomerReplyDelivery.stale_sends.update_all(status: "unknown", updated_at: Time.current)
    configuration = CustomerReplyMailer.configuration
    CustomerReplyDelivery.due.order(:next_attempt_at, :id).limit(BATCH_SIZE).includes(:customer_reply_preference).each do |delivery|
      claim = claim!(delivery, configuration)
      next unless claim

      status = send_reply(
        email: claim.fetch(:email), delivery_id: delivery.id, configuration: configuration,
        **claim.fetch(:links)
      )
      complete!(delivery, dispatch_time: claim.fetch(:dispatch_time), status: status)
    end
  end

  private

  def claim!(candidate, configuration)
    Conversation.transaction do
      conversation = Conversation.lock.find_by(id: candidate.customer_reply_preference&.conversation_id)
      next unless conversation

      preference = CustomerReplyPreference.lock.find_by(id: candidate.customer_reply_preference_id, conversation_id: conversation.id)
      delivery = CustomerReplyDelivery.due.lock.find_by(id: candidate.id)
      next unless delivery

      now = Time.current
      expires_at = delivery.created_at + CustomerReplyDelivery::MAX_AGE
      unless configuration && preference&.enabled? && preference.configured_inbox? && preference.generation == delivery.generation &&
          delivery.latest_reply_position > conversation.customer_read_reply_position && expires_at > now
        delivery.update!(status: "excluded", waiting_for_presence: false)
        next
      end

      active_until = CustomerReplyPresence.active_until(conversation, preference, now)
      if active_until
        delivery.update!(next_attempt_at: [active_until, expires_at].min, waiting_for_presence: true)
        next
      end

      links = CustomerReplyAccess.issue!(preference: preference, delivery: delivery)
      # Persist the dispatch boundary before the network call. If the process
      # dies from this point on, a different worker records unknown instead of resending.
      delivery.update!(status: "sending", attempts: delivery.attempts + 1, sending_started_at: now, waiting_for_presence: false)
      { email: preference.email, links: links, dispatch_time: delivery.sending_started_at }
    end
  end

  def send_reply(**arguments)
    CustomerReplyMailer.send_reply(**arguments)
  rescue StandardError => error
    Rails.logger.warn("Customer reply mail transport failed (#{error.class})")
    :unknown
  end

  def complete!(candidate, dispatch_time:, status:)
    CustomerReplyDelivery.transaction do
      delivery = CustomerReplyDelivery.lock.find_by(id: candidate.id, status: "sending", sending_started_at: dispatch_time)
      next unless delivery

      now = Time.current
      case status
      when :accepted
        delivery.update!(status: "accepted", accepted_at: now)
      when :retryable
        next_attempt_at = now + (30.seconds * 2**(delivery.attempts - 1))
        if delivery.attempts >= CustomerReplyDelivery::MAX_ATTEMPTS ||
            next_attempt_at >= delivery.created_at + CustomerReplyDelivery::MAX_AGE
          delivery.update!(status: "failed")
        else
          delivery.update!(status: "pending", next_attempt_at: next_attempt_at)
        end
      when :failed
        delivery.update!(status: "failed")
      else
        delivery.update!(status: "unknown")
      end
    end
  end
end
