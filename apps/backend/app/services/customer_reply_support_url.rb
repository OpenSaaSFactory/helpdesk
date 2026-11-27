require "uri"

class CustomerReplySupportUrl
  LOOPBACK_HOSTS = %w[localhost 127.0.0.1 ::1].freeze

  def self.parse(value)
    return unless value.is_a?(String) && value.ascii_only? && value.bytesize <= 2048 && !value.include?("\\")

    uri = URI.parse(value)
    return unless uri.host.present? && !uri.userinfo && !uri.fragment

    if uri.is_a?(URI::HTTPS) ||
        (uri.is_a?(URI::HTTP) && (Rails.env.development? || Rails.env.test?) && LOOPBACK_HOSTS.include?(uri.hostname))
      uri
    end
  rescue URI::InvalidURIError
    nil
  end
end
