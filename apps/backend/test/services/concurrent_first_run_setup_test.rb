require "test_helper"

class ConcurrentFirstRunSetupTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  setup do
    @original_token = ENV["HELPDESK_SETUP_TOKEN"]
    @setup_token = SecureRandom.hex(32)
    ENV["HELPDESK_SETUP_TOKEN"] = @setup_token
    @workspace_name = "Concurrent Installation"
    @emails = ["concurrent-owner@example.test", "competing-owner@example.test"]
    assert FirstRunSetup.available?
    @pristine = true
  end

  teardown do
    ENV["HELPDESK_SETUP_TOKEN"] = @original_token
    if @pristine
      users = User.where(email: @emails)
      workspaces = Workspace.where(name: @workspace_name)
      AgentSession.where(user: users).delete_all
      Membership.where(workspace: workspaces).delete_all
      Inbox.where(workspace: workspaces).delete_all
      workspaces.delete_all
      users.delete_all
      InstallationState.delete_by(id: InstallationState::SINGLETON_ID)
    end
  end

  test "only one of two concurrent setup requests creates an owner and workspace" do
    ready = Queue.new
    start = Queue.new
    workers = @emails.map do |email|
      Thread.new do
        Rails.application.executor.wrap do
          ready.push(true)
          raise "setup worker did not start" unless start.pop(timeout: 10)

          begin
            FirstRunSetup.create!(setup_token: @setup_token, workspace_name: @workspace_name, email: email,
              password: "concurrent-password")
            :created
          rescue FirstRunSetup::AlreadyCompleted
            :already_completed
          end
        end
      end
    end

    workers.size.times { assert ready.pop(timeout: 10), "setup worker did not initialize" }
    workers.size.times { start.push(true) }
    results = workers.map do |worker|
      assert worker.join(10), "setup request did not finish"
      worker.value
    end

    assert_equal [:already_completed, :created], results.sort
    assert_equal 1, Workspace.where(name: @workspace_name).count
    assert_equal 1, User.where(email: @emails).count
    workspace = Workspace.find_by!(name: @workspace_name)
    assert_equal 1, workspace.inboxes.count
    assert_equal 1, workspace.memberships.where(role: :admin).count
    assert InstallationState.find(InstallationState::SINGLETON_ID).completed_at.present?
  ensure
    workers&.each { |worker| worker.kill if worker.alive? }
    workers&.each do |worker|
      worker.join
    rescue StandardError
      # A failed worker is already surfaced by the join during the test.
    end
  end
end
