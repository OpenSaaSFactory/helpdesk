require "ipaddr"
require "socket"

class AgentWebPush
  UnsafeEndpoint = Class.new(StandardError)

  PROVIDERS = /\A(?:fcm\.googleapis\.com|(?:updates\.)?push\.services\.mozilla\.com|(?:[a-z0-9-]+\.)+push\.apple\.com|(?:[a-z0-9-]+\.)+notify\.windows\.com)\z/
  GLOBAL_IPV6 = IPAddr.new("2000::/3")
  NON_PUBLIC = %w[
    0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16 172.16.0.0/12
    192.0.0.0/24 192.0.2.0/24 192.88.99.0/24 192.168.0.0/16 198.18.0.0/15 198.51.100.0/24
    203.0.113.0/24 224.0.0.0/4 240.0.0.0/4 2001::/23 2001:db8::/32 2002::/16 3fff::/20
  ].map { |range| IPAddr.new(range) }.freeze

  def self.configuration
    public_key = ENV["HELPDESK_WEB_PUSH_PUBLIC_KEY"]
    private_key = ENV["HELPDESK_WEB_PUSH_PRIVATE_KEY"]
    subject = ENV["HELPDESK_WEB_PUSH_SUBJECT"]
    return unless valid_public_key?(public_key) && decoded_key(private_key)&.bytesize&.between?(1, 32) && subject.present?

    contact = URI.parse(subject)
    return unless (contact.is_a?(URI::MailTo) && contact.to.present?) ||
      (contact.is_a?(URI::HTTPS) && contact.host.present? && !contact.userinfo)

    key = WebPush::VapidKey.from_keys(public_key, private_key)
    return unless key.curve.check_key

    { public_key: public_key, private_key: private_key, subject: subject }
  rescue URI::InvalidURIError, OpenSSL::OpenSSLError
    nil
  end

  def self.endpoint_uri(endpoint)
    return unless endpoint.is_a?(String) && endpoint.ascii_only? && endpoint.bytesize.between?(1, 2048)

    uri = URI.parse(endpoint)
    return unless uri.is_a?(URI::HTTPS) && uri.port == 443 && !uri.userinfo && !uri.fragment &&
      uri.path.present? && uri.host && PROVIDERS.match?(uri.host.downcase)

    uri.host = uri.host.downcase
    uri
  rescue URI::InvalidURIError
    nil
  end

  def self.valid_browser_keys?(p256dh, auth)
    valid_public_key?(p256dh) && decoded_key(auth)&.bytesize == 16
  end

  def self.deliver(subscription:, notification:, configuration:, ttl:)
    uri = endpoint_uri(subscription.endpoint) || raise(UnsafeEndpoint)
    ip = resolve_public_address(uri.host)
    push = WebPush::Request.new(
      message: { notification_id: notification.id, workspace_id: notification.workspace_id }.to_json,
      subscription: { endpoint: uri.to_s, keys: { p256dh: subscription.p256dh, auth: subscription.push_auth } },
      vapid: configuration, ttl: ttl
    )

    # Pin the checked address while retaining the provider hostname for TLS.
    # Disable environment proxies and perform one request without redirects.
    http = Net::HTTP.new(uri.host, uri.port, nil)
    http.ipaddr = ip
    http.use_ssl = true
    http.open_timeout = 3
    http.read_timeout = 5
    http.write_timeout = 3
    http.max_retries = 0
    request = Net::HTTP::Post.new(uri.request_uri, push.headers)
    request["Topic"] = Base64.urlsafe_encode64([notification.id.delete("-")].pack("H*"), padding: false)
    request.body = push.body
    http.request(request)
  end

  def self.resolve_public_address(host)
    addresses = Timeout.timeout(3) do
      Addrinfo.getaddrinfo(host, 443, nil, :STREAM).map { |address| IPAddr.new(address.ip_address) }.uniq
    end
    raise SocketError if addresses.empty?
    if addresses.any? { |ip| (ip.ipv6? && !GLOBAL_IPV6.include?(ip)) || NON_PUBLIC.any? { |range| range.include?(ip) } }
      raise UnsafeEndpoint
    end

    (addresses.find(&:ipv4?) || addresses.first).to_s
  end
  private_class_method :resolve_public_address

  def self.valid_public_key?(value)
    decoded = decoded_key(value)
    return false unless decoded&.bytesize == 65 && decoded.getbyte(0) == 4

    group = OpenSSL::PKey::EC::Group.new("prime256v1")
    OpenSSL::PKey::EC::Point.new(group, OpenSSL::BN.new(decoded, 2)).on_curve?
  rescue OpenSSL::OpenSSLError
    false
  end
  private_class_method :valid_public_key?

  def self.decoded_key(value)
    return unless value.is_a?(String) && /\A[A-Za-z0-9_-]{1,87}={0,2}\z/.match?(value)

    Base64.urlsafe_decode64(value)
  rescue ArgumentError
    nil
  end
  private_class_method :decoded_key
end
