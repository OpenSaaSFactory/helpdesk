require "test_helper"

class WorkspaceInvitationsTest < ActionDispatch::IntegrationTest
  PASSWORD = "invitation-test-password"
  PREVIEW = "/api/v1/invitations/preview"
  ACCEPT = "/api/v1/invitations/accept"

  setup do
    @workspace = Workspace.create!(name: "Support")
    @headers = workspace_headers(@workspace, "admin@example.test", role: "admin")
    @path = "/api/v1/workspaces/#{@workspace.id}/invitations"
  end

  test "an administrator issues one pending invitation for a normalized email" do
    freeze_time do
      invite, token = issue("  Staff@Example.test  ")
      assert_equal %w[email expires_at id role status], invite.keys.sort
      assert_equal "staff@example.test", invite.fetch("email")
      assert_equal "agent", invite.fetch("role")
      assert_equal "pending", invite.fetch("status")
      assert_equal 7.days.from_now, Time.iso8601(invite.fetch("expires_at"))
      assert_equal "no-store", response.headers["Cache-Control"]

      stored = WorkspaceInvitation.find(invite.fetch("id"))
      assert_equal Digest::SHA256.hexdigest(token), stored.token_digest
      refute_includes stored.attributes.values, token

      get @path, headers: @headers
      assert_response :ok
      assert_equal [invite], response.parsed_body.fetch("invitations")
      refute_includes response.body, token

      assert_no_difference "WorkspaceInvitation.count" do
        post @path, headers: @headers, as: :json, params: { email: "STAFF@example.test", role: "admin" }
        assert_response :conflict
        assert_equal "invitation_already_pending", response.parsed_body.dig("error", "code")

        post @path, headers: @headers, as: :json, params: { email: "other@example.test", role: "owner" }
        assert_response :unprocessable_content
      end
    end
  end

  test "a new team member accepts once and receives a workspace session" do
    invite, token = issue("staff@example.test")
    post PREVIEW, as: :json, params: { invitation_token: token }
    assert_response :ok
    assert_equal({
      "workspace_name" => "Support", "email" => "staff@example.test", "role" => "agent", "requires_sign_in" => false
    }, response.parsed_body)

    assert_no_difference ["User.count", "Membership.count", "AgentSession.count"] do
      post ACCEPT, as: :json, params: { invitation_token: token, password: "too-short" }
      assert_response :unprocessable_content
    end

    assert_difference ["User.count", "Membership.count", "AgentSession.count"], 1 do
      post ACCEPT, as: :json, params: { invitation_token: token, password: PASSWORD }
      assert_response :ok
    end
    assert_equal @workspace.id, response.parsed_body.fetch("workspace_id")
    session = AgentSession.authenticate(response.parsed_body.fetch("token"))
    assert_equal "staff@example.test", session.user.email
    assert_equal "agent", @workspace.memberships.find_by!(user: session.user).role
    assert_equal "accepted", WorkspaceInvitation.find(invite.fetch("id")).status

    assert_no_difference ["User.count", "Membership.count", "AgentSession.count"] do
      post ACCEPT, as: :json, params: { invitation_token: token, password: PASSWORD }
      assert_response :not_found
      post PREVIEW, as: :json, params: { invitation_token: token }
      assert_response :not_found
    end
  end

  test "an existing user must sign in as the invited email and preserves other roles and password" do
    other = Workspace.create!(name: "Other support")
    existing = User.create!(email: "registered@example.test", password: PASSWORD)
    other_membership = Membership.create!(workspace: other, user: existing, role: "agent")
    original_digest = existing.password_digest
    invite, token = issue("registered@example.test", role: "admin")

    post PREVIEW, as: :json, params: { invitation_token: token }
    assert_response :ok
    assert_equal true, response.parsed_body.fetch("requires_sign_in")

    assert_no_difference ["User.count", "Membership.count", "AgentSession.count"] do
      post ACCEPT, as: :json, params: { invitation_token: token, password: PASSWORD }
      assert_response :forbidden
      post ACCEPT, headers: @headers, as: :json, params: { invitation_token: token }
      assert_response :forbidden
      assert_equal "forbidden", response.parsed_body.dig("error", "code")
    end
    assert WorkspaceInvitation.find(invite.fetch("id")).pending?

    assert_difference "Membership.count", 1 do
      post ACCEPT, headers: auth_headers(existing), as: :json, params: { invitation_token: token }
      assert_response :ok
    end
    assert_equal @workspace.id, response.parsed_body.fetch("workspace_id")
    assert_equal "admin", @workspace.memberships.find_by!(user: existing).role
    assert_equal "agent", other_membership.reload.role
    assert_equal original_digest, existing.reload.password_digest
  end

  test "acceptance cannot elevate an existing membership and inviting a member conflicts" do
    registered = User.create!(email: "later@example.test", password: PASSWORD)
    _, token = issue(registered.email, role: "admin")
    membership = Membership.create!(workspace: @workspace, user: registered, role: "agent")

    assert_no_difference "Membership.count" do
      post ACCEPT, headers: auth_headers(registered), as: :json, params: { invitation_token: token }
      assert_response :ok
    end
    assert_equal "agent", membership.reload.role

    post @path, headers: @headers, as: :json, params: { email: registered.email, role: "admin" }
    assert_response :conflict
    assert_equal "already_workspace_member", response.parsed_body.dig("error", "code")
  end

  test "expired and revoked invites cannot be accepted and can be reissued" do
    expired, expired_token = issue("staff@example.test")
    travel 8.days do
      post PREVIEW, as: :json, params: { invitation_token: expired_token }
      assert_response :not_found
      post ACCEPT, as: :json, params: { invitation_token: expired_token, password: PASSWORD }
      assert_response :not_found

      headers = auth_headers(User.find_by!(email: "admin@example.test"))
      get @path, headers: headers
      assert_response :ok
      assert_equal "expired", response.parsed_body.fetch("invitations").sole.fetch("status")

      current, revoked_token = issue("staff@example.test", headers: headers)
      refute_equal expired.fetch("id"), current.fetch("id")
      delete "#{@path}/#{current.fetch("id")}", headers: headers
      assert_response :no_content
      delete "#{@path}/#{current.fetch("id")}", headers: headers
      assert_response :no_content
      post PREVIEW, as: :json, params: { invitation_token: revoked_token }
      assert_response :not_found
      post ACCEPT, as: :json, params: { invitation_token: revoked_token, password: PASSWORD }
      assert_response :not_found
      _, replacement_token = issue("staff@example.test", headers: headers)
      refute_equal revoked_token, replacement_token
    end
  end

  test "agents and administrators of a different workspace cannot access an invitation" do
    invite, = issue("staff@example.test")
    agent_headers = workspace_headers(@workspace, "agent@example.test", role: "agent")
    other = Workspace.create!(name: "Other support")
    other_headers = workspace_headers(other, "other-admin@example.test", role: "admin")

    get @path
    assert_response :unauthorized
    [agent_headers, other_headers].each do |headers|
      get @path, headers: headers
      assert_response :not_found
      post @path, headers: headers, as: :json, params: { email: "foreign@example.test" }
      assert_response :not_found
      delete "#{@path}/#{invite.fetch("id")}", headers: headers
      assert_response :not_found
    end
    delete "/api/v1/workspaces/#{other.id}/invitations/#{invite.fetch("id")}", headers: other_headers
    assert_response :not_found
    assert WorkspaceInvitation.find(invite.fetch("id")).pending?
  end

  private

  def issue(email, role: nil, headers: @headers)
    payload = { email: email }
    payload[:role] = role if role
    post @path, headers: headers, as: :json, params: payload
    assert_response :created
    data = response.parsed_body
    [data.fetch("invitation"), data.fetch("invitation_token")]
  end

  def workspace_headers(workspace, email, role:)
    user = User.create!(email: email, password: PASSWORD)
    Membership.create!(workspace: workspace, user: user, role: role)
    auth_headers(user)
  end

  def auth_headers(user)
    _, token = AgentSession.issue!(user: user)
    { "Authorization" => "Bearer #{token}" }
  end
end
