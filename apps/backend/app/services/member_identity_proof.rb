require "base64"
require "openssl"
require "uri"

class MemberIdentityProof
  Invalid = Class.new(StandardError)
  TOKEN_LIMIT = 4096
  MAX_LIFETIME = 5.minutes.to_i
  CLOCK_SKEW = 30.seconds.to_i
  PROFILE_LENGTHS = { "name" => 120, "email" => 254, "phone" => 40 }.freeze

  def self.verify!(token, source:, inbox:)
    unless token.is_a?(String) && token.bytesize <= TOKEN_LIMIT && token.ascii_only? &&
        /\A[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\z/.match?(token)
      raise Invalid
    end

    header_part, body_part, signature_part = token.split(".")
    header = parse(header_part)
    raise Invalid unless header == { "alg" => "HS256", "typ" => "JWT" }

    key = IdentitySigningKey.decrypt(source)
    raise Invalid unless key

    expected = OpenSSL::HMAC.digest("SHA256", key, "#{header_part}.#{body_part}")
    signature = Base64.urlsafe_decode64(signature_part)
    raise Invalid unless ActiveSupport::SecurityUtils.secure_compare(signature, expected)

    payload = parse(body_part)
    validate_claims!(payload, source: source, inbox: inbox)
    [payload.fetch("sub"), profile_attributes(payload.fetch("profile", {}))]
  rescue ArgumentError, JSON::ParserError, ActiveSupport::MessageEncryptor::InvalidMessage
    raise Invalid
  end

  def self.parse(value)
    JSON.parse(Base64.urlsafe_decode64(value), max_nesting: 10)
  end

  def self.validate_claims!(payload, source:, inbox:)
    raise Invalid unless payload.is_a?(Hash) && payload["iss"] == source.id && payload["aud"] == inbox.id

    member, issued_at, expires_at = payload.values_at("sub", "iat", "exp")
    now = Time.current.to_i
    unless valid_text?(member, 255) && issued_at.is_a?(Integer) && expires_at.is_a?(Integer) &&
        issued_at <= now + CLOCK_SKEW && expires_at > now && (expires_at - issued_at).between?(1, MAX_LIFETIME)
      raise Invalid
    end
  end

  def self.profile_attributes(profile)
    raise Invalid unless profile.is_a?(Hash)

    profile.slice(*PROFILE_LENGTHS.keys).each_with_object({}) do |(field, value), attributes|
      unless value.nil? || (valid_text?(value, PROFILE_LENGTHS.fetch(field)) &&
          (field != "email" || URI::MailTo::EMAIL_REGEXP.match?(value)))
        raise Invalid
      end

      attributes[field] = value
    end
  end

  def self.valid_text?(value, limit)
    value.is_a?(String) && value.valid_encoding? && value.bytesize <= limit && value.present? && !value.include?("\0")
  end
  private_class_method :parse, :validate_claims!, :profile_attributes, :valid_text?
end
