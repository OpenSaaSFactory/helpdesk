require "test_helper"

class RealtimeAccessTest < ActionCable::Channel::TestCase
  tests HelpdeskChannel

  setup do
    @workspace = Workspace.create!(name: "Realtime support")
    @other_workspace = Workspace.create!(name: "Other support")
    @inbox = Inbox.create!(workspace: @workspace, name: "Web chat")
    @user = User.create!(email: "realtime@example.test", password: "long-test-password")
    @membership = Membership.create!(workspace: @workspace, user: @user, role: "agent")
    @agent_session = AgentSession.issue!(user: @user).first
    @visitor_session = VisitorSession.issue!(inbox: @inbox).first
  end

  test "agent can subscribe to the workspace membership stream" do
    stub_connection helpdesk_session: @agent_session
    subscribe audience: "agent", workspace_id: @workspace.id

    assert subscription.confirmed?
    assert_has_stream HelpdeskChannel.workspace_stream(@workspace.id)
  end

  test "agent cannot subscribe to another workspace or after losing membership" do
    stub_connection helpdesk_session: @agent_session
    subscribe audience: "agent", workspace_id: @other_workspace.id

    assert subscription.rejected?

    @membership.destroy!
    subscribe audience: "agent", workspace_id: @workspace.id

    assert subscription.rejected?
  end

  test "visitor receives a stream scoped to the authenticated visitor session" do
    stub_connection helpdesk_session: @visitor_session
    subscribe audience: "visitor", workspace_id: @other_workspace.id

    assert subscription.confirmed?
    assert_has_stream HelpdeskChannel.visitor_stream(@visitor_session.id)
  end

  test "personal notification streams derive their agent from the authenticated session" do
    stub_connection helpdesk_session: @agent_session
    subscribe audience: "agent_notifications", workspace_id: @workspace.id, user_id: SecureRandom.uuid
    assert subscription.confirmed?
    assert_has_stream HelpdeskChannel.agent_notifications_stream(@workspace.id, @user.id)

    subscribe audience: "agent_notifications", workspace_id: @other_workspace.id
    assert subscription.rejected?

    @membership.destroy!
    subscribe audience: "agent_notifications", workspace_id: @workspace.id
    assert subscription.rejected?

    stub_connection helpdesk_session: @visitor_session
    subscribe audience: "agent_notifications", workspace_id: @workspace.id
    assert subscription.rejected?
  end

  test "member streams derive identity and inbox from the session and reject revoked members" do
    source = IdentitySource.create!(workspace: @workspace, name: "Store", signing_key_ciphertext: "test-ciphertext")
    @inbox.update!(identity_source: source)
    member = Contact.create!(workspace: @workspace, identity_source: source, external_member_id: "member-1")
    visitor_session, = VisitorSession.issue_member!(inbox: @inbox, contact: member)
    source_other_inbox = Inbox.create!(workspace: @workspace, name: "Second site", identity_source: source)

    stub_connection helpdesk_session: visitor_session
    subscribe audience: "visitor", workspace_id: @other_workspace.id, inbox_id: source_other_inbox.id, contact_id: SecureRandom.uuid
    assert subscription.confirmed?
    assert_has_stream HelpdeskChannel.member_stream(@workspace.id, @inbox.id, member.id)

    visitor_session.revoke!
    subscribe audience: "visitor"
    assert subscription.rejected?
  end

  test "expired or wrong audience sessions cannot subscribe" do
    stub_connection helpdesk_session: @visitor_session
    subscribe audience: "agent", workspace_id: @workspace.id

    assert subscription.rejected?

    @visitor_session.update!(expires_at: 1.minute.ago)
    subscribe audience: "visitor"

    assert subscription.rejected?
  end
end
