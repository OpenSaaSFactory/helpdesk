require "base64"
require "openssl"
require "uri"

class CustomerReplyAccess < ApplicationRecord
  TTL = 30.days
  REFERENCE = /\A([0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})\.([A-Za-z0-9_-]{43})\z/
  PURPOSES = %w[reply unsubscribe].freeze

  belongs_to :customer_reply_preference
  delegate :conversation, to: :customer_reply_preference

  def self.issue!(preference:, delivery:)
    origin = CustomerReplyMailer.public_origin
    raise ArgumentError, "A public origin is required for reply email links." unless origin

    access = create_or_find_by!(delivery_id: delivery.id) do |record|
      record.customer_reply_preference = preference
      record.generation = preference.generation
      record.expires_at = TTL.from_now
    end
    unless access.customer_reply_preference_id == preference.id && access.generation == preference.generation
      raise ActiveRecord::RecordNotFound
    end

    {
      reply_url: "#{origin}/customer/reply#reply=#{access.reference('reply')}",
      unsubscribe_url: "#{origin}/customer/reply#unsubscribe=#{access.reference('unsubscribe')}"
    }
  end

  def self.find_reference!(value, purpose:)
    match = REFERENCE.match(value) if value.is_a?(String) && value.bytesize == 80 && value.ascii_only?
    raise ActiveRecord::RecordNotFound unless match && PURPOSES.include?(purpose)

    access = includes(customer_reply_preference: { conversation: [:contact, :inbox] }).find(match[1])
    unless ActiveSupport::SecurityUtils.secure_compare(value, access.reference(purpose)) && access.current?
      raise ActiveRecord::RecordNotFound
    end

    access
  end

  def reference(purpose)
    raise ArgumentError, "Invalid customer reply reference purpose." unless PURPOSES.include?(purpose)

    # A retry reconstructs the same link without storing a usable bearer.
    material = [purpose, id, customer_reply_preference_id, generation].join(":")
    key = Rails.application.key_generator.generate_key("helpdesk/customer-reply-reference/v1", 32)
    digest = OpenSSL::HMAC.digest("SHA256", key, material)
    "#{id}.#{Base64.urlsafe_encode64(digest, padding: false)}"
  end

  def current?
    preference = customer_reply_preference
    expires_at > Time.current && preference.enabled? && generation == preference.generation
  end

  def with_current
    conversation.with_lock do
      customer_reply_preference.with_lock do
        raise ActiveRecord::RecordNotFound unless current?

        yield conversation, customer_reply_preference
      end
    end
  end

  def support_url
    url = CustomerReplySupportUrl.parse(conversation.inbox.customer_reply_return_url)
    return unless url

    mode = conversation.contact.member? ? "member" : "guest"
    url.fragment = URI.encode_www_form(helpdesk_reply: reference("reply"), inbox: conversation.inbox_id, mode: mode)
    url.to_s
  rescue URI::InvalidURIError, URI::InvalidComponentError
    nil
  end
end
