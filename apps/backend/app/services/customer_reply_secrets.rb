require "openssl"

class CustomerReplySecrets
  CIPHER = "aes-256-gcm"

  def self.encrypt(value, purpose:)
    encryptor.encrypt_and_sign(value, purpose: purpose)
  end

  def self.decrypt(value, purpose:)
    encryptor.decrypt_and_verify(value, purpose: purpose)
  end

  def self.digest(value, purpose:)
    key = Rails.application.key_generator.generate_key("helpdesk-customer-reply-digest/#{purpose}", 32)
    OpenSSL::HMAC.hexdigest("SHA256", key, value)
  end

  def self.encryptor
    length = ActiveSupport::MessageEncryptor.key_len(CIPHER)
    key = Rails.application.key_generator.generate_key("helpdesk-customer-reply-encryption", length)
    ActiveSupport::MessageEncryptor.new(key, cipher: CIPHER, serializer: JSON)
  end
  private_class_method :encryptor
end
