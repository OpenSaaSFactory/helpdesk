class CustomerReplySession < ApplicationRecord
  include SessionToken

  TTL = 30.minutes

  belongs_to :customer_reply_access
  delegate :conversation, to: :customer_reply_access

  def self.issue!(access:)
    remaining = access.expires_at - Time.current
    raise ActiveRecord::RecordNotFound unless remaining.positive? && access.current? && !access.conversation.contact.member?

    issue_token!(customer_reply_access: access, expires_in: [TTL, remaining].min)
  end

  def self.authenticate(token)
    session = super
    session if session&.active?
  end

  def active?
    expires_at > Time.current && customer_reply_access.current? &&
      customer_reply_access.customer_reply_preference.configured_inbox? && !conversation.contact.member?
  end

  def conversation_id
    conversation.id
  end

  def with_active
    customer_reply_access.with_current do |conversation, _preference|
      raise ActiveRecord::RecordNotFound unless active?

      yield conversation
    end
  end
end
