require "test_helper"

class ConcurrentWorkspaceInvitationTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  setup do
    @email = "concurrent-#{SecureRandom.hex(8)}@example.test"
    @workspaces = [
      Workspace.create!(name: "First support team"),
      Workspace.create!(name: "Second support team")
    ]
  end

  teardown do
    workspace_ids = @workspaces.map(&:id)
    WorkspaceInvitation.where(workspace_id: workspace_ids).delete_all
    Membership.where(workspace_id: workspace_ids).delete_all
    if (user = User.find_by(email: @email))
      AgentSession.where(user: user).delete_all
      user.destroy!
    end
    Workspace.where(id: workspace_ids).delete_all
  end

  test "simultaneous issuance leaves only one pending invite for a workspace and email" do
    workspace_id = @workspaces.first.id
    outcomes = concurrently([workspace_id, workspace_id]) do |id|
      WorkspaceInvitation.issue!(workspace: Workspace.find(id), email: @email, role: "agent")
      :issued
    rescue WorkspaceInvitation::AlreadyPending
      :duplicate
    end

    assert_equal [:duplicate, :issued], outcomes.sort
    assert_equal 1, WorkspaceInvitation.pending.where(workspace_id: workspace_id, email: @email).count
  end

  test "simultaneous acceptance of one link creates only one membership and session" do
    invitation, = WorkspaceInvitation.issue!(workspace: @workspaces.first, email: @email, role: "agent")
    outcomes = concurrently([invitation.id, invitation.id]) { |id| accept(id) }

    assert_equal [:accepted, :not_found], outcomes.sort
    user = User.find_by!(email: @email)
    assert_equal 1, Membership.where(user: user, workspace_id: @workspaces.first.id).count
    assert_equal 1, AgentSession.where(user: user).count
  end

  test "concurrent links for the same new email in different workspaces require sign in for the second membership" do
    invitations = @workspaces.map do |workspace|
      invitation, = WorkspaceInvitation.issue!(workspace: workspace, email: @email, role: "agent")
      invitation.id
    end
    outcomes = concurrently(invitations) { |id| accept(id) }

    assert_equal [:accepted, :forbidden], outcomes.sort
    user = User.find_by!(email: @email)
    assert_equal 1, Membership.where(user: user).count
    assert_equal 1, AgentSession.where(user: user).count
    assert_equal 1, WorkspaceInvitation.pending.where(id: invitations).count
  end

  private

  def accept(id)
    AcceptWorkspaceInvitation.call(
      invitation: WorkspaceInvitation.find(id), authenticated_user: nil,
      authorization_present: false, password: "invitation-test-password"
    )
    :accepted
  rescue ActiveRecord::RecordNotFound
    :not_found
  rescue AcceptWorkspaceInvitation::Forbidden
    :forbidden
  end

  def concurrently(inputs)
    ready = Queue.new
    start = Queue.new
    workers = inputs.map do |input|
      Thread.new do
        Rails.application.executor.wrap do
          ready.push(true)
          raise "concurrent invitation test start timed out" unless start.pop(timeout: 10)

          yield input
        end
      end
    end

    workers.size.times { assert ready.pop(timeout: 10), "invitation worker did not initialize" }
    workers.size.times { start.push(true) }
    workers.map do |worker|
      assert worker.join(10), "invitation operation did not finish"
      worker.value
    end
  ensure
    workers&.each { |worker| worker.kill if worker.alive? }
    workers&.each do |worker|
      worker.join
    rescue StandardError
      # The join above surfaces failures, so a second join only cleans up.
    end
  end
end
