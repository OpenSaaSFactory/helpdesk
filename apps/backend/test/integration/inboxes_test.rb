require "test_helper"

class InboxesTest < ActionDispatch::IntegrationTest
  setup do
    @workspace = Workspace.create!(name: "Support")
    @other_workspace = Workspace.create!(name: "Separate account")
    @initial_inbox = Inbox.create!(workspace: @workspace, name: "Website")
    Inbox.create!(workspace: @other_workspace, name: "Private")
    @admin_token = token_for("inbox-admin@example.test", @workspace, :admin)
    @agent_token = token_for("inbox-agent@example.test", @workspace, :agent)
    @other_admin_token = token_for("other-admin@example.test", @other_workspace, :admin)
    @inboxes_path = "/api/v1/workspaces/#{@workspace.id}/inboxes"
  end

  test "workspace administrators can list and create public widget inboxes" do
    get @inboxes_path, headers: auth(@admin_token)
    assert_response :ok
    expected = {
      "id" => @initial_inbox.id, "name" => "Website", "identity_source_id" => nil,
      "customer_reply_notifications" => {
        "configured" => CustomerReplyMailer.configuration.present?, "enabled" => false, "return_url" => nil
      }
    }
    assert_equal [expected], response.parsed_body.fetch("inboxes")

    assert_difference -> { @workspace.inboxes.count }, 1 do
      post @inboxes_path, params: { name: "  Second site  " }, headers: auth(@admin_token), as: :json
      assert_response :created
    end

    inbox = response.parsed_body.fetch("inbox")
    assert_equal "Second site", inbox.fetch("name")
    assert_equal @workspace.id, Inbox.find(inbox.fetch("id")).workspace_id
    post "/api/v1/inboxes/#{inbox.fetch('id')}/visitor_sessions", params: {}, as: :json
    assert_response :created
  end

  test "inbox management rejects agents and administrators from other workspaces" do
    assert_no_difference "Inbox.count" do
      [@agent_token, @other_admin_token].each do |token|
        get @inboxes_path, headers: auth(token)
        assert_response :not_found
        post @inboxes_path, params: { name: "Unauthorized" }, headers: auth(token), as: :json
        assert_response :not_found
      end

      get @inboxes_path
      assert_response :unauthorized
      post @inboxes_path, params: { name: "   " }, headers: auth(@admin_token), as: :json
      assert_response :unprocessable_content
    end
  end

  private

  def token_for(email, workspace, role)
    user = User.create!(email: email, password: "member-password")
    Membership.create!(workspace: workspace, user: user, role: role)
    AgentSession.issue!(user: user).last
  end

  def auth(token)
    { "Authorization" => "Bearer #{token}" }
  end
end
