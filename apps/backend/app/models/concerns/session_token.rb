require "digest"
require "securerandom"

module SessionToken
  extend ActiveSupport::Concern

  TOKEN_BYTES = 32
  TOKEN_PATTERN = /\A[A-Za-z0-9_-]{43}\z/

  class_methods do
    def authenticate(token)
      return unless valid_token?(token)

      where("expires_at > ?", Time.current).find_by(token_digest: digest(token))
    end

    private

    def valid_token?(token)
      token.is_a?(String) && token.ascii_only? && TOKEN_PATTERN.match?(token)
    end

    def issue_token!(expires_in:, **attributes)
      token = SecureRandom.urlsafe_base64(TOKEN_BYTES)
      session = create!(attributes.merge(token_digest: digest(token), expires_at: expires_in.from_now))
      [session, token]
    end

    def digest(token)
      Digest::SHA256.hexdigest(token)
    end
  end
end
