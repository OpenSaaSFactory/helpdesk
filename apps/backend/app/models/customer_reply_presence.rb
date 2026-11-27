class CustomerReplyPresence < ApplicationRecord
  MAX_SEQUENCE = (2**53) - 1
  RETENTION = VisitorSession::TTL

  belongs_to :conversation
  belongs_to :visitor_session, optional: true
  belongs_to :customer_reply_session, optional: true

  # Called while the conversation is locked. A closed tab's last sequence is
  # kept after its lease ends so an earlier request cannot reactivate it.
  def self.record!(conversation:, session:, tab_id:, sequence:, active:, message_id:)
    presence = find_or_initialize_by(conversation_id: conversation.id, tab_id: tab_id)
    return if presence.persisted? && sequence <= presence.sequence

    message = conversation.messages.find_by!(id: message_id, sender_type: "agent") if message_id
    presence.update!(
      visitor_session: session.is_a?(VisitorSession) ? session : nil,
      customer_reply_session: session.is_a?(CustomerReplySession) ? session : nil,
      sequence: sequence,
      active_until: active ? lease_duration.from_now : nil
    )
    if message && message.position > conversation.customer_read_reply_position
      conversation.update_columns(customer_read_reply_position: message.position)
    end
    CustomerReplyDelivery.recheck_presence!(conversation) if !active || message
  end

  def self.active_until(conversation, preference, now)
    live = where(conversation_id: conversation.id).where("active_until > ?", now)
    visitor_sessions = VisitorSession.where(revoked_at: nil).where("expires_at > ?", now).select(:id)
    reply_sessions = CustomerReplySession.joins(:customer_reply_access)
      .where("customer_reply_sessions.expires_at > ?", now)
      .where(customer_reply_accesses: { customer_reply_preference_id: preference.id, generation: preference.generation })
      .select(:id)
    live.where(visitor_session_id: visitor_sessions).or(live.where(customer_reply_session_id: reply_sessions)).maximum(:active_until)
  end

  def self.prune
    where(updated_at: ...RETENTION.ago).in_batches(of: 500).delete_all
  end

  def self.lease_duration
    seconds = Integer(ENV.fetch("HELPDESK_CUSTOMER_REPLY_PRESENCE_SECONDS", "90"), 10, exception: false)
    seconds = 90 unless seconds&.between?(1, 300)
    seconds.seconds
  end
  private_class_method :lease_duration
end
