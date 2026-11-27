require "test_helper"

class ConcurrentVisitorMessageTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  setup do
    @workspace = Workspace.create!(name: "Concurrent support")
    @inbox = Inbox.create!(workspace: @workspace, name: "Website")
    @visitor_session, = VisitorSession.issue!(inbox: @inbox)
  end

  teardown do
    next unless @workspace

    VisitorSession.where(workspace_id: @workspace.id).update_all(current_conversation_id: nil)
    [OutboxEvent, Message, Conversation, VisitorSession, Inbox, Contact, IdentitySource].each do |model|
      model.where(workspace_id: @workspace.id).delete_all
    end
    @workspace.destroy!
  end

  test "simultaneous delivery attempts share one conversation message and outbox event" do
    client_message_id = SecureRandom.uuid
    results = concurrently([@visitor_session.id, @visitor_session.id]) do |session|
      CreateVisitorMessage.call(visitor_session: session, client_message_id: client_message_id, body: "Hello")
    end

    assert_equal 1, results.count(&:created)
    assert_equal 1, results.map { |result| result.message.id }.uniq.length
    assert_equal 1, Conversation.where(workspace_id: @workspace.id).count
    assert_equal 1, Message.where(workspace_id: @workspace.id).count
    assert_equal 1, OutboxEvent.where(workspace_id: @workspace.id).count
  end

  test "simultaneous first messages from different member sessions choose one conversation" do
    source = @workspace.identity_sources.create!(name: "Website", signing_key_ciphertext: "synthetic")
    @inbox.update!(identity_source: source)
    contact = @workspace.contacts.create!(identity_source: source, external_member_id: "first-member")
    sessions = Array.new(2) { VisitorSession.issue_member!(inbox: @inbox, contact: contact).first.id }

    results = concurrently(sessions) do |session|
      CreateVisitorMessage.call(visitor_session: session, client_message_id: SecureRandom.uuid, body: "Hello")
    end

    assert_equal 2, results.count(&:created)
    assert_equal 1, results.map { |result| result.message.conversation_id }.uniq.length
    conversation = Conversation.where(workspace_id: @workspace.id).sole
    assert_equal contact.id, conversation.contact_id
    assert_nil conversation.visitor_session_id
    assert_equal 2, conversation.messages.count
    assert_equal 2, VisitorSession.where(current_conversation_id: conversation.id).count
  end

  private

  def concurrently(session_ids)
    ready = Queue.new
    start = Queue.new
    workers = session_ids.map do |id|
      Thread.new do
        Rails.application.executor.wrap do
          session = VisitorSession.find(id)
          ready.push(true)
          raise "concurrent test start timed out" unless start.pop(timeout: 10)

          yield session
        end
      end
    end

    workers.size.times { assert ready.pop(timeout: 10), "message worker did not initialize" }
    workers.size.times { start.push(true) }
    workers.map do |worker|
      assert worker.join(10), "message write did not finish"
      worker.value
    end
  ensure
    workers&.each { |worker| worker.kill if worker.alive? }
    workers&.each do |worker|
      worker.join
    rescue StandardError
      # A failed worker is already surfaced by the join during the test.
    end
  end
end
