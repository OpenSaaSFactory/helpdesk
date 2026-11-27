require "net/smtp"
require "uri"

class CustomerReplyMailer
  TransportTimeout = Class.new(Timeout::Error)
  NETWORK_ERRORS = [Timeout::Error, IOError, SocketError, SystemCallError, OpenSSL::SSL::SSLError, Net::ProtocolError].freeze

  def self.configuration
    origin = public_origin
    host = ENV["HELPDESK_SMTP_HOST"]
    from = ENV["HELPDESK_SMTP_FROM"]
    security = ENV.fetch("HELPDESK_SMTP_SECURITY", "").presence || "starttls"
    port = Integer(ENV.fetch("HELPDESK_SMTP_PORT", "").presence || "587", 10, exception: false)
    username = ENV["HELPDESK_SMTP_USERNAME"].presence
    password = ENV["HELPDESK_SMTP_PASSWORD"].presence
    return unless origin && host.present? && valid_address?(from) && port&.between?(1, 65_535)
    return unless %w[starttls tls].include?(security) || (security == "plain" && local_transport_allowed?)
    return unless username.nil? == password.nil?

    { host: host, port: port, from: from, security: security, username: username, password: password }
  end

  def self.public_origin
    value = ENV["HELPDESK_CUSTOMER_REPLY_ORIGIN"].presence || ENV["HELPDESK_PUBLIC_ORIGIN"].to_s.split(",").first
    return if value.blank?

    uri = URI.parse(value.strip)
    localhost = %w[127.0.0.1 localhost ::1].include?(uri.hostname)
    secure = uri.is_a?(URI::HTTPS) || (uri.is_a?(URI::HTTP) && localhost && local_transport_allowed?)
    return unless secure && uri.host.present? && !uri.userinfo && !uri.query && !uri.fragment && ["", "/"].include?(uri.path)

    uri.to_s.delete_suffix("/")
  rescue URI::InvalidURIError
    nil
  end

  def self.local_transport_allowed?
    Rails.env.development? || Rails.env.test?
  end
  private_class_method :local_transport_allowed?

  def self.send_code(email:, code:)
    send_email(email: email, subject: "상담 이메일 인증 코드",
      body: "상담 이메일 인증 코드\n\n#{code}\n\n요청한 곳에서 이 코드를 입력하세요.\n",
      identifier: SecureRandom.uuid, configuration: configuration)
  end

  def self.send_reply(email:, reply_url:, unsubscribe_url:, delivery_id:, configuration:)
    body = <<~TEXT
      상담 답변이 도착했습니다.

      답변 확인하기
      #{reply_url}

      이 상담의 알림 끄기
      #{unsubscribe_url}
    TEXT
    send_email(email: email, subject: "상담 답변이 도착했습니다", body: body,
      identifier: delivery_id, configuration: configuration)
  end

  def self.send_email(email:, subject:, body:, identifier:, configuration:)
    return :failed unless configuration && valid_address?(email)

    from = configuration.fetch(:from)
    domain = from.split("@").last
    message = [
      "From: #{from}",
      "To: #{email}",
      "Subject: =?UTF-8?B?#{Base64.strict_encode64(subject)}?=",
      "Date: #{Time.current.rfc2822}",
      "Message-ID: <#{identifier}@#{domain}>",
      "MIME-Version: 1.0",
      "Content-Type: text/plain; charset=UTF-8",
      "Content-Transfer-Encoding: base64",
      "",
      Base64.strict_encode64(body).scan(/.{1,76}/).join("\r\n")
    ].join("\r\n")

    smtp = Net::SMTP.new(configuration.fetch(:host), configuration.fetch(:port),
      tls: configuration[:security] == "tls", starttls: configuration[:security] == "starttls" ? :always : false)
    smtp.open_timeout = 4
    smtp.read_timeout = 8
    may_have_submitted = false
    accepted = false

    Timeout.timeout(25, TransportTimeout) do
      smtp.start(helo: domain, user: configuration[:username], password: configuration[:password]) do |connection|
        connection.mailfrom(from)
        connection.rcptto(email)
        # The block starts only after the relay agrees to enter DATA.
        connection.data do |writer|
          may_have_submitted = true
          writer.write(message)
        end
        accepted = true
      end
    end
    :accepted
  rescue Net::SMTPServerBusy
    accepted ? :accepted : :retryable
  rescue Net::SMTPAuthenticationError, Net::SMTPFatalError, Net::SMTPSyntaxError, Net::SMTPUnsupportedCommand
    accepted ? :accepted : :failed
  rescue *NETWORK_ERRORS
    return :accepted if accepted

    may_have_submitted ? :unknown : :retryable
  end
  private_class_method :send_email

  def self.valid_address?(address)
    address.is_a?(String) && address.ascii_only? && address.bytesize <= 254 && URI::MailTo::EMAIL_REGEXP.match?(address)
  end
  private_class_method :valid_address?
end
