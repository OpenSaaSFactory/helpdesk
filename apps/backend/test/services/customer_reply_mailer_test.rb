require "test_helper"
require "socket"

class CustomerReplyMailerTest < ActiveSupport::TestCase
  SMTP_ENV = {
    "HELPDESK_CUSTOMER_REPLY_ORIGIN" => "http://127.0.0.1:3000",
    "HELPDESK_SMTP_HOST" => "127.0.0.1",
    "HELPDESK_SMTP_SECURITY" => "plain",
    "HELPDESK_SMTP_PORT" => nil,
    "HELPDESK_SMTP_FROM" => "support@example.test",
    "HELPDESK_SMTP_USERNAME" => nil,
    "HELPDESK_SMTP_PASSWORD" => nil
  }.freeze

  setup do
    @previous_environment = ENV.to_h.slice(*SMTP_ENV.keys)
    ENV.update(SMTP_ENV)
  end

  teardown do
    SMTP_ENV.each_key { |key| ENV[key] = @previous_environment[key] }
  end

  test "reply mail submits generic UTF-8 content and distinct opaque links" do
    captured = smtp_exchange(data_response: "250 Accepted", quit_response: nil) do
      result = CustomerReplyMailer.send_reply(
        email: "customer@example.test",
        reply_url: "https://helpdesk.example.test/customer/reply#reply=one",
        unsubscribe_url: "https://helpdesk.example.test/customer/reply#unsubscribe=two",
        delivery_id: "eee2f97e-4a2a-49e5-a3bf-af561444ce57",
        configuration: CustomerReplyMailer.configuration
      )
      assert_equal :accepted, result
    end

    headers, encoded = captured.split("\r\n\r\n", 2)
    body = Base64.decode64(encoded)
    assert_includes headers, "Subject: =?UTF-8?B?#{Base64.strict_encode64('상담 답변이 도착했습니다')}?="
    assert_includes headers, "Message-ID: <eee2f97e-4a2a-49e5-a3bf-af561444ce57@example.test>"
    assert_includes body, "https://helpdesk.example.test/customer/reply#reply=one"
    assert_includes body, "https://helpdesk.example.test/customer/reply#unsubscribe=two"
  end

  test "explicit SMTP rejections and a lost acknowledgement have distinct outcomes" do
    {
      "451 Known temporary failure" => :retryable,
      "550 Known permanent failure" => :failed,
      nil => :unknown
    }.each do |relay_response, expected|
      smtp_exchange(data_response: relay_response) do
        assert_equal expected, CustomerReplyMailer.send_code(email: "customer@example.test", code: "123456")
      end
    end
  end

  test "configuration requires both a mail relay and a trusted public origin" do
    ["http://example.test", "https://user@helpdesk.example.test", "https://helpdesk.example.test/path"].each do |origin|
      ENV["HELPDESK_CUSTOMER_REPLY_ORIGIN"] = origin
      assert_nil CustomerReplyMailer.configuration
    end
  end

  test "custom deployment environments require HTTPS and encrypted SMTP" do
    original = Rails.env
    Rails.env = "staging"
    assert_nil CustomerReplyMailer.public_origin

    ENV["HELPDESK_CUSTOMER_REPLY_ORIGIN"] = "https://helpdesk.example.test"
    assert_nil CustomerReplyMailer.configuration

    ENV["HELPDESK_SMTP_SECURITY"] = "starttls"
    assert_equal "starttls", CustomerReplyMailer.configuration.fetch(:security)
  ensure
    Rails.env = original
  end

  private

  def smtp_exchange(data_response:, quit_response: "221 Goodbye")
    server = TCPServer.new("127.0.0.1", 0)
    ENV["HELPDESK_SMTP_PORT"] = server.addr[1].to_s
    relay = Thread.new do
      captured = []
      socket = server.accept
      socket.write("220 test-transport ESMTP\r\n")
      while (line = socket.gets)
        case line
        when /\AEHLO /, /\AMAIL FROM:/, /\ARCPT TO:/
          socket.write("250 OK\r\n")
        when /\ADATA/
          socket.write("354 Send message\r\n")
          while (data = socket.gets) && data != ".\r\n"
            captured << data
          end
          break unless data_response

          socket.write("#{data_response}\r\n")
        when /\AQUIT/
          socket.write("#{quit_response}\r\n") if quit_response
          break
        else
          raise "Unexpected SMTP command during transport test"
        end
      end
      captured.join
    ensure
      socket&.close
    end

    yield
    relay.value
  ensure
    server&.close
    relay&.kill if relay&.alive?
  end
end
