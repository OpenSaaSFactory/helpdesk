require "test_helper"

class ChannelActivityTest < ActionDispatch::IntegrationTest
  setup do
    @workspace = Workspace.create!(name: "External channels")
    @admin = User.create!(email: "channel-admin@example.test", password: "test-password")
    Membership.create!(workspace: @workspace, user: @admin, role: "admin")
    _, @admin_token = AgentSession.issue!(user: @admin)
    @connector_token = SecureRandom.hex(24)
    @settings = {
      "HELPDESK_CONNECTOR_WORKSPACE_ID" => @workspace.id,
      "HELPDESK_CONNECTOR_TOKEN" => @connector_token,
      "HELPDESK_CONNECTOR_URL" => "http://127.0.0.1:1"
    }
    @original_settings = ENV.to_h.slice(*@settings.keys)
    ENV.update(@settings)
    @action_path = "/api/v1/workspaces/#{@workspace.id}/channel/actions"
  end

  teardown do
    @settings.each_key { |key| ENV.delete(key) }
    ENV.update(@original_settings)
  end

  test "an ambiguous submission is recorded and the same action is not redispatched" do
    command = { request_id: SecureRandom.uuid, kind: "sms", to: "01012345678", body: "Test only" }
    assert_difference "ChannelAction.count", 1 do
      post @action_path, params: command, headers: auth(@admin_token), as: :json
      assert_response :created
      first = response.parsed_body.fetch("action")
      assert_equal "unknown", first.fetch("status")

      post @action_path, params: command, headers: auth(@admin_token), as: :json
      assert_response :ok
      assert_equal first, response.parsed_body.fetch("action")
      post @action_path, params: command.merge(body: "Changed"), headers: auth(@admin_token), as: :json
      assert_response :conflict
    end
  end

  test "connector event ingestion requires the connector token and deduplicates deliveries" do
    payload = {
      event_id: "provider-event", kind: "sms", provider_id: "provider-message", status: "received",
      direction: "inbound", from: "01012345678", to: "07012345678", occurred_at: Time.current.iso8601, body: "Test"
    }
    assert_difference "ChannelEvent.count", 1 do
      post "/api/v1/channel/events", params: payload, headers: auth(@admin_token), as: :json
      assert_response :unauthorized
      2.times do
        post "/api/v1/channel/events", params: payload, headers: auth(@connector_token), as: :json
        assert_response :no_content
      end
    end
    get "/api/v1/workspaces/#{@workspace.id}/channel/events", headers: auth(@admin_token)
    assert_response :ok
    assert_equal ["provider-event"], response.parsed_body.fetch("events").pluck("event_id")
  end

  test "connector access is hidden from members and when the connector is disabled" do
    Membership.find_by!(workspace: @workspace, user: @admin).update!(role: "agent")
    get @action_path, headers: auth(@admin_token)
    assert_response :not_found

    Membership.find_by!(workspace: @workspace, user: @admin).update!(role: "admin")
    ENV.delete("HELPDESK_CONNECTOR_URL")
    get @action_path, headers: auth(@admin_token)
    assert_response :not_found
  end

  private

  def auth(token)
    { "Authorization" => "Bearer #{token}" }
  end
end
