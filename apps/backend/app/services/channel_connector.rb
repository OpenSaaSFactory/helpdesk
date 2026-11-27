require "net/http"

class ChannelConnector
  def self.workspace_id
    ENV["HELPDESK_CONNECTOR_WORKSPACE_ID"].presence if token && ENV["HELPDESK_CONNECTOR_URL"].present?
  end

  def self.token
    value = ENV["HELPDESK_CONNECTOR_TOKEN"]
    value if value && value.bytesize >= 32
  end

  def self.dispatch(action)
    endpoint = URI.join(ENV.fetch("HELPDESK_CONNECTOR_URL"), "/v1/actions")
    return { status: "unknown" } unless endpoint.is_a?(URI::HTTP) && endpoint.host

    request = Net::HTTP::Post.new(endpoint)
    request["Authorization"] = "Bearer #{token}"
    request["Content-Type"] = "application/json"
    request.body = JSON.generate(request_id: action.request_id, kind: action.kind, to: action.destination, body: action.body)

    client = Net::HTTP.new(endpoint.host, endpoint.port)
    client.use_ssl = endpoint.scheme == "https"
    client.open_timeout = 3
    client.read_timeout = 10
    client.max_retries = 0
    response = client.request(request)
    return { status: "unknown" } unless response.is_a?(Net::HTTPSuccess)

    result = JSON.parse(response.body.to_s)
    return { status: "unknown" } unless result.is_a?(Hash)
    return { status: "rejected" } if result["status"] == "rejected"

    id = result["provider_id"]
    if result["status"] == "accepted" && id.is_a?(String) && id.match?(/\A[A-Za-z0-9_-]{1,100}\z/)
      { status: "accepted", provider_id: id }
    else
      { status: "unknown" }
    end
  rescue URI::Error, IOError, SocketError, Timeout::Error, SystemCallError, OpenSSL::SSL::SSLError, JSON::ParserError
    { status: "unknown" }
  end
end
