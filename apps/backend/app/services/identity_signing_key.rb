require "securerandom"

class IdentitySigningKey
  PURPOSE = "helpdesk-member-signing-key"

  def self.configured?
    ENV["SECRET_KEY_BASE"].present?
  end

  def self.generate
    SecureRandom.hex(32)
  end

  def self.encrypt(key)
    encryptor.encrypt_and_sign(key, purpose: PURPOSE)
  end

  def self.decrypt(source)
    encryptor.decrypt_and_verify(source.signing_key_ciphertext, purpose: PURPOSE)
  end

  def self.encryptor
    cipher = "aes-256-gcm"
    length = ActiveSupport::MessageEncryptor.key_len(cipher)
    key = Rails.application.key_generator.generate_key(PURPOSE, length)
    ActiveSupport::MessageEncryptor.new(key, cipher: cipher, serializer: JSON)
  end
  private_class_method :encryptor
end
