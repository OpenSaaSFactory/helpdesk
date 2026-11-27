require "uri"

class CustomerReplyPreference < ApplicationRecord
  InvalidEmail = Class.new(StandardError)
  EMAIL_PURPOSE = "verified-email"

  belongs_to :workspace
  belongs_to :inbox
  belongs_to :contact
  belongs_to :conversation
  has_many :customer_email_challenges

  def self.for_conversation!(conversation)
    find_or_create_by!(conversation: conversation) do |record|
      record.workspace_id = conversation.workspace_id
      record.inbox_id = conversation.inbox_id
      record.contact_id = conversation.contact_id
    end
  end

  def self.normalize_email(raw)
    email = raw.strip if raw.is_a?(String) && raw.ascii_only? && raw.bytesize <= 256
    unless email && email.bytesize <= 254 && URI::MailTo::EMAIL_REGEXP.match?(email)
      raise InvalidEmail, "Provide a valid email address."
    end

    local, domain = email.split("@", 2)
    "#{local}@#{domain.downcase}"
  end

  def self.email_digest(email)
    CustomerReplySecrets.digest(email, purpose: EMAIL_PURPOSE)
  end

  def self.configured_inbox?(inbox, contact:)
    return false unless inbox.customer_reply_notifications_enabled?
    return true unless contact.member?

    contact.identity_source_id == inbox.identity_source_id && CustomerReplySupportUrl.parse(inbox.customer_reply_return_url).present?
  end

  def configured_inbox?
    self.class.configured_inbox?(inbox, contact: contact)
  end

  def enabled?
    enabled_at.present? && revoked_at.nil?
  end

  def email
    CustomerReplySecrets.decrypt(email_ciphertext, purpose: EMAIL_PURPOSE) if email_ciphertext
  end

  def masked_email
    return unless enabled?

    local, domain = email.split("@", 2)
    "#{local[0]}***@#{domain}"
  end

  # Callers serialize preference changes with their conversation row lock.
  def enable!(verified_email)
    digest = self.class.email_digest(verified_email)
    return self if enabled? && email_digest == digest

    update!(
      email_ciphertext: CustomerReplySecrets.encrypt(verified_email, purpose: EMAIL_PURPOSE),
      email_digest: digest,
      generation: generation + 1,
      enabled_at: Time.current,
      enabled_after_position: conversation.messages.maximum(:position).to_i,
      revoked_at: nil
    )
    self
  end

  def revoke!
    return unless enabled? || customer_email_challenges.pending_verification.exists?

    update!(
      email_ciphertext: nil, email_digest: nil, generation: generation + 1, revoked_at: Time.current
    )
    customer_email_challenges.pending_verification.update_all(
      invalidated_at: Time.current, email_ciphertext: nil, code_ciphertext: nil
    )
  end
end
