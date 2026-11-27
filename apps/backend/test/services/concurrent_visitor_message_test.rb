require "test_helper"

class ConcurrentVisitorMessageTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  setup do
    @workspace = Workspace.create!(name: "Concurrent support")
    inbox = Inbox.create!(workspace: @workspace, name: "Website")
    @visitor_session, = VisitorSession.issue!(inbox: inbox)
  end

  teardown do
    next unless @workspace

    [OutboxEvent, Message, Conversation, VisitorSession, Inbox].each do |model|
      model.where(workspace_id: @workspace.id).delete_all
    end
    @workspace.destroy!
  end

  test "simultaneous delivery attempts share one conversation message and outbox event" do
    ready = Queue.new
    start = Queue.new
    client_message_id = SecureRandom.uuid
    workers = Array.new(2) do
      Thread.new do
        Rails.application.executor.wrap do
          session = VisitorSession.find(@visitor_session.id)
          ready.push(true)
          raise "concurrent test start timed out" unless start.pop(timeout: 10)

          CreateVisitorMessage.call(visitor_session: session, client_message_id: client_message_id, body: "Hello")
        end
      end
    end

    workers.size.times { assert ready.pop(timeout: 10), "message worker did not initialize" }
    workers.size.times { start.push(true) }
    results = workers.map do |worker|
      assert worker.join(10), "message write did not finish"
      worker.value
    end

    assert_equal 1, results.count(&:created)
    assert_equal 1, results.map { |result| result.message.id }.uniq.length
    assert_equal 1, Conversation.where(workspace_id: @workspace.id).count
    assert_equal 1, Message.where(workspace_id: @workspace.id).count
    assert_equal 1, OutboxEvent.where(workspace_id: @workspace.id).count
  ensure
    workers&.each { |worker| worker.kill if worker.alive? }
    workers&.each do |worker|
      worker.join
    rescue StandardError
      # A failed worker is already surfaced by the join during the test.
    end
  end
end
