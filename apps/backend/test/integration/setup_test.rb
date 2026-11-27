require "test_helper"

class SetupTest < ActionDispatch::IntegrationTest
  setup do
    @original_token = ENV["HELPDESK_SETUP_TOKEN"]
    @setup_token = SecureRandom.hex(32)
    ENV["HELPDESK_SETUP_TOKEN"] = @setup_token
  end

  teardown do
    ENV["HELPDESK_SETUP_TOKEN"] = @original_token
  end

  test "a fresh installation creates the owner workspace and default inbox in one setup" do
    get "/api/v1/setup"
    assert_response :ok
    assert_equal({ "available" => true }, response.parsed_body)
    assert_equal "no-store", response.headers["Cache-Control"]

    assert_difference ["User.count", "Workspace.count", "Membership.count", "Inbox.count", "AgentSession.count"], 1 do
      post "/api/v1/setup", params: setup_input, as: :json
      assert_response :created
    end

    account = AgentSession.authenticate(response.parsed_body.fetch("token")).user
    workspace = Workspace.find(response.parsed_body.fetch("workspace_id"))
    assert_equal "owner@example.test", account.email
    assert_equal "Helpdesk Support", workspace.name
    assert_equal "admin", account.memberships.find_by!(workspace: workspace).role
    assert_equal "웹 상담", workspace.inboxes.find(response.parsed_body.fetch("inbox_id")).name
    assert InstallationState.find(InstallationState::SINGLETON_ID).completed_at.present?

    ENV["HELPDESK_SETUP_TOKEN"] = SecureRandom.hex(32)
    get "/api/v1/setup"
    assert_equal({ "available" => false }, response.parsed_body)
    assert_no_difference ["User.count", "Workspace.count", "Membership.count", "Inbox.count", "AgentSession.count"] do
      post "/api/v1/setup", params: setup_input.merge(setup_token: ENV["HELPDESK_SETUP_TOKEN"]), as: :json
      assert_response :conflict
      assert_equal "setup_already_completed", response.parsed_body.dig("error", "code")
    end
  end

  test "setup remains inaccessible without a configured token or with incorrect credentials" do
    assert_no_difference ["User.count", "Workspace.count", "InstallationState.count"] do
      ENV.delete("HELPDESK_SETUP_TOKEN")
      get "/api/v1/setup"
      assert_equal({ "available" => false }, response.parsed_body)
      post "/api/v1/setup", params: setup_input, as: :json
      assert_response :not_found

      ENV["HELPDESK_SETUP_TOKEN"] = @setup_token
      post "/api/v1/setup", params: setup_input.merge(setup_token: @setup_token.reverse), as: :json
      assert_response :unauthorized
    end
    filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
    assert_equal "[FILTERED]", filter.filter("setup_token" => @setup_token).fetch("setup_token")
  end

  test "existing installations retain normal sign in and cannot be provisioned again" do
    account = User.create!(email: "legacy@example.test", password: "legacy-password")
    workspace = Workspace.create!(name: "Existing Workspace")
    Membership.create!(workspace: workspace, user: account, role: :admin)

    get "/api/v1/setup"
    assert_equal({ "available" => false }, response.parsed_body)
    assert_no_difference ["User.count", "Workspace.count", "Membership.count", "Inbox.count"] do
      post "/api/v1/setup", params: setup_input, as: :json
      assert_response :conflict
    end

    post "/api/v1/agent/sessions", params: { email: account.email, password: "legacy-password" }, as: :json
    assert_response :created
    assert_equal account, AgentSession.authenticate(response.parsed_body.fetch("token")).user
  end

  test "invalid account creation rolls back the workspace and permits retry" do
    assert_no_difference ["User.count", "Workspace.count", "Membership.count", "Inbox.count", "InstallationState.count"] do
      post "/api/v1/setup", params: setup_input.merge(email: "not an email"), as: :json
      assert_response :unprocessable_content
    end

    post "/api/v1/setup", params: setup_input, as: :json
    assert_response :created
  end

  test "a database failure after creating the owner rolls back all provisioning" do
    connection = Inbox.connection
    connection.execute("ALTER TABLE inboxes ADD CONSTRAINT fail_setup_inbox CHECK (name <> '웹 상담')")

    assert_no_difference ["User.count", "Workspace.count", "Membership.count", "Inbox.count", "InstallationState.count"] do
      assert_raises(ActiveRecord::StatementInvalid) { FirstRunSetup.create!(**setup_input) }
    end

    connection.execute("ALTER TABLE inboxes DROP CONSTRAINT fail_setup_inbox")
    post "/api/v1/setup", params: setup_input, as: :json
    assert_response :created
  end

  private

  def setup_input
    { setup_token: @setup_token, workspace_name: "  Helpdesk Support  ", email: "Owner@Example.Test", password: "set-up-password" }
  end
end
