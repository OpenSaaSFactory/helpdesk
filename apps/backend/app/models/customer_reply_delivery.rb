class CustomerReplyDelivery < ApplicationRecord
  MAX_AGE = 24.hours
  MAX_ATTEMPTS = 5
  STALE_SEND = 2.minutes
  GROUPING_STATUSES = %w[pending sending accepted unknown].freeze

  belongs_to :customer_reply_preference
  belongs_to :outbox_event

  scope :due, -> { where(status: "pending", next_attempt_at: ..Time.current) }
  scope :stale_sends, -> { where(status: "sending", sending_started_at: ..STALE_SEND.ago) }

  # Called in the same locked conversation transaction as the message/outbox.
  def self.record!(conversation, event, message)
    return unless CustomerReplyMailer.configuration

    preference = CustomerReplyPreference.find_by(conversation_id: conversation.id)
    return unless preference&.enabled? && preference.configured_inbox? &&
      message.position > preference.enabled_after_position

    scope = for_generation(preference)
    latest = scope.order(first_reply_position: :desc).lock.first
    return if latest && message.position <= latest.latest_reply_position

    now = Time.current
    if latest&.status == "pending" && latest.created_at + MAX_AGE <= now
      latest.update!(status: "excluded", waiting_for_presence: false)
    end

    if latest && GROUPING_STATUSES.include?(latest.status) &&
        conversation.customer_read_reply_position < latest.latest_reply_position
      latest.update!(latest_reply_position: message.position)
    else
      scope.create!(
        outbox_event: event, first_reply_position: message.position, latest_reply_position: message.position,
        next_attempt_at: now + initial_delay
      )
    end
  end

  def self.for_generation(preference)
    where(customer_reply_preference: preference, generation: preference.generation)
  end

  def self.recheck_presence!(conversation)
    preference = CustomerReplyPreference.find_by(conversation_id: conversation.id)
    return unless preference&.enabled?

    scope = for_generation(preference).where(status: "pending")
    now = Time.current
    scope.where(latest_reply_position: ..conversation.customer_read_reply_position)
      .update_all(status: "excluded", waiting_for_presence: false, updated_at: now)
    scope.where(waiting_for_presence: true).update_all(next_attempt_at: now, waiting_for_presence: false, updated_at: now)
  end

  def self.work_due?
    due.exists? || stale_sends.exists?
  end

  def self.initial_delay
    seconds = Integer(ENV.fetch("HELPDESK_CUSTOMER_REPLY_DELAY_SECONDS", "120"), 10, exception: false)
    seconds = 120 unless seconds&.between?(0, 3_600)
    seconds.seconds
  end
  private_class_method :initial_delay

  def public_status
    status == "sending" ? "pending" : status
  end
end
