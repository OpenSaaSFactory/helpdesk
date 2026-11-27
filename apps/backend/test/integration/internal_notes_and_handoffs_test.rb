require "test_helper"

class InternalNotesAndHandoffsTest < ActionDispatch::IntegrationTest
  include ActionCable::TestHelper

  VISITOR_MESSAGES = "/api/v1/visitor/conversation/messages"
  RETURN_MESSAGES = "/api/v1/customer_reply/messages"

  setup do
    @workspace = Workspace.create!(name: "Support")
    @other_workspace = Workspace.create!(name: "Other team")
    @inbox = Inbox.create!(workspace: @workspace, name: "Website")
    @author, @author_token = create_agent(@workspace, "author")
    @recipient, @recipient_token = create_agent(@workspace, "recipient")
    @colleague, @colleague_token = create_agent(@workspace, "colleague")
    @outsider, @outsider_token = create_agent(@other_workspace, "outsider")
    @visitor, @visitor_token = VisitorSession.issue!(inbox: @inbox)
    @customer_message = send_customer_message(@visitor)
    @conversation = @customer_message.conversation
    @path = conversation_path(@conversation)
    @notifications_path = "/api/v1/workspaces/#{@workspace.id}/notifications"
  end

  test "explicit repeated mentions notify each teammate once and keep self mentions as timeline text" do
    payload = note_payload(prefix: "🧾 Check the refund", mentions: [@recipient, @author, @recipient])
    assert_difference ["ConversationTimelineEntry.count", "AgentNotification.count", "OutboxEvent.count"], 1 do
      entry = post_note(payload)
      assert_equal "internal_note", entry.fetch("kind")
      assert_equal payload.fetch(:body), entry.fetch("body")
      assert_equal @author.id, entry.dig("author", "user_id")
      assert_equal [@recipient.id, @author.id, @recipient.id], entry.fetch("mentions").pluck("user_id")
      assert_equal payload.fetch(:mentions).pluck(:start), entry.fetch("mentions").pluck("start")
      assert_equal entry, post_note(payload, expected: :ok)

      post_note(payload.merge(body: "#{payload.fetch(:body)} before lunch"), expected: :conflict)
      post_note(payload.merge(mentions: payload.fetch(:mentions).first(1)), expected: :conflict)

      get @notifications_path, headers: bearer(@recipient_token)
      assert_response :ok
      alert = response.parsed_body.fetch("notifications").find { |item| item.fetch("type") == "conversation_mentioned" }
      assert alert
      assert_equal @conversation.id, alert.fetch("conversation_id")
      assert_equal entry.fetch("id"), alert.fetch("timeline_entry_id")
      assert_nil alert.fetch("read_at")
      refute_includes response.body, payload.fetch(:body)

      [@author_token, @colleague_token].each do |token|
        get @notifications_path, headers: bearer(token)
        assert_response :ok
        refute_includes response.parsed_body.fetch("notifications").pluck("type"), "conversation_mentioned"
        get "#{@notifications_path}/#{alert.fetch('id')}", headers: bearer(token)
        assert_response :not_found
      end
      get "#{@notifications_path}/#{alert.fetch('id')}", headers: bearer(@recipient_token)
      assert_response :ok
      assert_equal entry.fetch("id"), response.parsed_body.dig("notification", "timeline_entry_id")
    end

    alert = AgentNotification.find_by!(kind: "conversation_mentioned")
    assert_difference "OutboxEvent.count", 1 do
      2.times do
        patch "#{@notifications_path}/#{alert.id}", headers: bearer(@recipient_token)
        assert_response :ok
        assert response.parsed_body.dig("notification", "read_at")
      end
    end

    assert_no_difference "AgentNotification.count" do
      entry = post_note(note_payload(prefix: "Ask @#{@colleague.email} later"))
      assert_empty entry.fetch("mentions")
    end
  end

  test "invalid and removed mention targets reject the whole note, and revocation protects prior alerts" do
    recipient_membership = Membership.find_by!(workspace: @workspace, user: @recipient)
    original = post_note(note_payload(mentions: [@recipient]))
    alert = AgentNotification.find_by!(kind: "conversation_mentioned", membership: recipient_membership)
    old_name = original.fetch("mentions").sole.fetch("name")
    @recipient.update!(email: "renamed@example.test")
    recipient_membership.destroy!

    nonexistent_account = Struct.new(:id, :email).new(SecureRandom.uuid, "unknown@example.test")
    invalid_offset = note_payload(mentions: [@colleague])
    invalid_offset[:mentions].first[:start] += 1
    assert_no_difference ["ConversationTimelineEntry.count", "AgentNotification.count", "OutboxEvent.count"] do
      [@recipient, @outsider, nonexistent_account].each do |target|
        post_note(note_payload(mentions: [@colleague, target]), expected: 422)
      end
      post_note(invalid_offset, expected: 422)
      post_note(note_payload(prefix: "가" * 4_001), expected: 422)
    end

    get "#{@path}/timeline", params: { around: original.fetch("id") }, headers: bearer(@recipient_token)
    assert_response :not_found
    get "#{@notifications_path}/#{alert.id}", headers: bearer(@recipient_token)
    assert_response :not_found

    entries = timeline(around: original.fetch("id")).fetch("entries")
    persisted_note = entries.find { |entry| entry.fetch("id") == original.fetch("id") }
    assert_equal old_name, persisted_note.fetch("mentions").sole.fetch("name")
    assert_equal @recipient.id, persisted_note.fetch("mentions").sole.fetch("user_id")
  end

  test "a rejected notification insert rolls note and outbox writes back with it" do
    payload = note_payload(mentions: [@recipient])
    ApplicationRecord.with_connection do |connection|
      connection.add_check_constraint(:agent_notifications, "kind <> 'conversation_mentioned'",
        name: "reject_mentions_in_rollback_test", validate: false)
      begin
        assert_no_difference ["ConversationTimelineEntry.count", "AgentNotification.count", "OutboxEvent.count"] do
          assert_raises(ActiveRecord::StatementInvalid) { post_note(payload) }
        end
      ensure
        connection.remove_check_constraint(:agent_notifications, name: "reject_mentions_in_rollback_test")
      end
    end

    entry = post_note(payload)
    assert_equal entry.fetch("id"), AgentNotification.find_by!(kind: "conversation_mentioned").timeline_entry_id
  end

  test "the same request ID can be used by another author or in another conversation" do
    another_visitor, = VisitorSession.issue!(inbox: @inbox)
    another_path = conversation_path(send_customer_message(another_visitor).conversation)
    payload = note_payload

    assert_difference "ConversationTimelineEntry.count", 3 do
      entries = [post_note(payload), post_note(payload, token: @recipient_token), post_note(payload, path: another_path)]
      assert_equal 3, entries.pluck("id").uniq.size
    end
  end

  test "notes and handoffs stay outside visitor, member and email return histories" do
    @inbox.update!(customer_reply_notifications_enabled: true)
    preference = CustomerReplyPreference.for_conversation!(@conversation).enable!("customer@example.test")
    access = CustomerReplyAccess.create!(customer_reply_preference: preference, generation: preference.generation,
      delivery_id: SecureRandom.uuid, expires_at: 1.day.from_now)
    _, return_token = CustomerReplySession.issue!(access: access)
    member_session, member_token = create_member_session
    member_conversation = send_customer_message(member_session, "Member question").conversation
    original_attributes = customer_state(@conversation)
    get @path, headers: bearer(@author_token)
    assert_response :ok
    original_read_state = response.parsed_body.fetch("conversation").slice("unread_count", "last_read_message_id")

    with_customer_reply_mailer do
      assert_no_difference ["Message.count", "ConversationRead.count", "CustomerReplyDelivery.count"] do
        post_note(note_payload(mentions: [@recipient]))
        post_note(note_payload(mentions: [@recipient]), path: conversation_path(member_conversation))
      end
      assert_equal original_attributes, customer_state(@conversation.reload)
      get @path, headers: bearer(@author_token)
      assert_response :ok
      assert_equal original_read_state, response.parsed_body.fetch("conversation").slice("unread_count", "last_read_message_id")

      assert_no_difference "CustomerReplyDelivery.count" do
        patch @path, params: { assignee_id: @recipient.id }, headers: bearer(@author_token), as: :json
        assert_response :ok
      end
      assert_difference("CustomerReplyDelivery.count", 1) { post_public_reply("Public answer") }
    end

    get VISITOR_MESSAGES, headers: bearer(@visitor_token)
    assert_response :ok
    assert_equal ["Hello", "Public answer"], response.parsed_body.fetch("messages").pluck("body")
    get VISITOR_MESSAGES, params: { conversation_id: member_conversation.id }, headers: bearer(member_token)
    assert_response :ok
    assert_equal ["Member question"], response.parsed_body.fetch("messages").pluck("body")
    get RETURN_MESSAGES, headers: bearer(return_token)
    assert_response :ok
    assert_equal ["Hello", "Public answer"], response.parsed_body.fetch("messages").pluck("body")
    assert_equal %w[id status], response.parsed_body.fetch("conversation").keys.sort

    [@visitor_token, member_token, return_token].each do |token|
      get "#{@path}/timeline", headers: bearer(token)
      assert_response :unauthorized
      post_note(note_payload, token: token, expected: :unauthorized)
    end
    get "#{@path}/timeline", headers: bearer(@outsider_token)
    assert_response :not_found
    post_note(note_payload, token: @outsider_token, expected: :not_found)
  end

  test "outbox invalidates staff timelines and only the mentioned personal stream" do
    member_session, = create_member_session
    member_conversation = send_customer_message(member_session, "Member question").conversation
    PublishOutboxJob.new.perform
    workspace_stream = HelpdeskChannel.workspace_stream(@workspace.id)
    recipient_stream = HelpdeskChannel.agent_notifications_stream(@workspace.id, @recipient.id)
    streams_without_messages = [
      HelpdeskChannel.workspace_stream(@other_workspace.id),
      HelpdeskChannel.agent_notifications_stream(@workspace.id, @author.id),
      HelpdeskChannel.agent_notifications_stream(@workspace.id, @colleague.id),
      HelpdeskChannel.visitor_stream(@visitor.id),
      HelpdeskChannel.member_stream(@workspace.id, member_conversation.inbox_id, member_conversation.contact_id)
    ]
    ([workspace_stream, recipient_stream] + streams_without_messages).each { |stream| clear_messages(stream) }

    post_note(note_payload(mentions: [@recipient]))
    post_note(note_payload(mentions: [@recipient]), path: conversation_path(member_conversation))

    assert_no_difference "AgentNotification.count" do
      assert_broadcasts(workspace_stream, 2) do
        assert_broadcasts(recipient_stream, 2) { PublishOutboxJob.new.perform }
      end
      assert_broadcast_on(workspace_stream, { type: "conversation.timeline_changed", conversation_id: @conversation.id })
      assert_broadcast_on(workspace_stream, { type: "conversation.timeline_changed", conversation_id: member_conversation.id })
      assert_broadcast_on(recipient_stream, { type: "notification.changed" })
      assert_no_broadcasts(workspace_stream) { PublishOutboxJob.new.perform }
      assert_broadcasts(recipient_stream, 2)
    end
    streams_without_messages.each { |stream| assert_no_broadcasts(stream) }

    patch @path, params: { assignee_id: @recipient.id }, headers: bearer(@author_token), as: :json
    assert_response :ok
    assert_no_broadcasts(HelpdeskChannel.visitor_stream(@visitor.id)) do
      assert_broadcast_on(workspace_stream, { type: "conversation.changed", conversation_id: @conversation.id }) do
        assert_broadcast_on(recipient_stream, { type: "notification.changed" }) { PublishOutboxJob.new.perform }
      end
    end

    patch @path, params: { status: "resolved", assignee_id: nil }, headers: bearer(@author_token), as: :json
    assert_response :ok
    assert_broadcast_on(HelpdeskChannel.visitor_stream(@visitor.id), { type: "conversation.changed", conversation_id: @conversation.id }) do
      PublishOutboxJob.new.perform
    end
  end

  test "actual assignee transitions append an actor and snapshots without duplicating no-op alerts" do
    @conversation.update!(assignee_id: @colleague.id)
    assert_empty timeline.fetch("entries").select { |entry| entry.fetch("kind") == "assignment_changed" }
    assert_difference ["ConversationTimelineEntry.count", "AgentNotification.count"], 1 do
      patch @path, params: { assignee_id: @recipient.id }, headers: bearer(@author_token), as: :json
      assert_response :ok
    end
    assert_no_difference ["ConversationTimelineEntry.count", "AgentNotification.count", "OutboxEvent.count"] do
      patch @path, params: { assignee_id: @recipient.id }, headers: bearer(@author_token), as: :json
      assert_response :ok
      patch @path, params: { assignee_id: @outsider.id }, headers: bearer(@author_token), as: :json
      assert_response 422
    end
    assert_no_difference "AgentNotification.count" do
      assert_difference "ConversationTimelineEntry.count", 1 do
        patch @path, params: { assignee_id: nil, status: "resolved" }, headers: bearer(@recipient_token), as: :json
        assert_response :ok
      end
    end

    note = post_note(note_payload(mentions: [@recipient]))
    assert @conversation.reload.resolved?
    entries = timeline.fetch("entries")
    assert_equal %w[message assignment_changed assignment_changed internal_note], entries.pluck("kind")
    assigned, unassigned = entries[1, 2]
    assert_equal @author.id, assigned.dig("actor", "user_id")
    assert_equal @colleague.id, assigned.dig("previous_assignee", "user_id")
    assert_equal @recipient.id, assigned.dig("assignee", "user_id")
    assert_equal @recipient.id, unassigned.dig("actor", "user_id")
    assert_equal assigned.fetch("assignee"), unassigned.fetch("previous_assignee")
    assert_nil unassigned.fetch("assignee")
    assert_equal note.fetch("id"), entries.last.fetch("id")

    get @notifications_path, headers: bearer(@recipient_token)
    assert_response :ok
    assert_equal %w[conversation_mentioned conversation_assigned conversation_started],
      response.parsed_body.fetch("notifications").pluck("type")
  end

  test "timeline cursors and older note anchors are limited to their original conversation" do
    older_note = post_note(note_payload(prefix: "Older note", mentions: [@recipient]))
    context_reply = post_public_reply("First public answer")
    later_note = post_note(note_payload(prefix: "Later note"))
    latest_reply = post_public_reply("Second public answer")

    latest = timeline(limit: 2)
    assert_equal [later_note.fetch("id"), latest_reply.fetch("id")], latest.fetch("entries").pluck("id")
    assert_nil latest.fetch("next_cursor")
    previous = timeline(cursor: latest.fetch("previous_cursor"), limit: 2)
    assert_equal [older_note.fetch("id"), context_reply.fetch("id")], previous.fetch("entries").pluck("id")
    assert_equal latest.fetch("entries"), timeline(cursor: previous.fetch("next_cursor"), limit: 2).fetch("entries")

    anchored = timeline(token: @recipient_token, around: older_note.fetch("id"), limit: 3)
    assert_equal [@customer_message.id, older_note.fetch("id"), context_reply.fetch("id")], anchored.fetch("entries").pluck("id")
    assert_equal "First public answer", anchored.fetch("entries").last.dig("message", "body")

    another_visitor, = VisitorSession.issue!(inbox: @inbox)
    another_path = conversation_path(send_customer_message(another_visitor).conversation)
    get "#{another_path}/timeline", params: { around: older_note.fetch("id") }, headers: bearer(@author_token)
    assert_response :not_found
    get "#{@path}/timeline", params: { around: @customer_message.id }, headers: bearer(@author_token)
    assert_response :not_found
    get "#{another_path}/timeline", params: { cursor: latest.fetch("previous_cursor") }, headers: bearer(@author_token)
    assert_response 422

    other_inbox = Inbox.create!(workspace: @other_workspace, name: "Other website")
    outsider_visitor, = VisitorSession.issue!(inbox: other_inbox)
    outsider_path = conversation_path(send_customer_message(outsider_visitor).conversation)
    get "#{outsider_path}/timeline", params: { around: older_note.fetch("id") }, headers: bearer(@outsider_token)
    assert_response :not_found
  end

  private

  def create_agent(workspace, name)
    user = User.create!(email: "#{name}@example.test", password: "test-password")
    Membership.create!(workspace: workspace, user: user, role: "agent")
    _, token = AgentSession.issue!(user: user)
    [user, token]
  end

  def create_member_session
    source = IdentitySource.create!(workspace: @workspace, name: "Members", signing_key_ciphertext: "test-ciphertext")
    inbox = Inbox.create!(workspace: @workspace, identity_source: source, name: "Member website")
    customer = Contact.create!(workspace: @workspace, identity_source: source, external_member_id: "member")
    VisitorSession.issue_member!(inbox: inbox, contact: customer)
  end

  def send_customer_message(session, body = "Hello")
    CreateVisitorMessage.call(visitor_session: session, client_message_id: SecureRandom.uuid, body: body).message
  end

  def conversation_path(conversation)
    "/api/v1/workspaces/#{conversation.workspace_id}/conversations/#{conversation.id}"
  end

  def bearer(token)
    { "Authorization" => "Bearer #{token}" }
  end

  def note_payload(prefix: "Check the refund", mentions: [])
    body = prefix.dup
    ranges = mentions.map do |user|
      body << " "
      start = body.encode(Encoding::UTF_16LE).bytesize / 2
      body << "@#{user.email}"
      { user_id: user.id, start: start, end: body.encode(Encoding::UTF_16LE).bytesize / 2 }
    end
    { client_request_id: SecureRandom.uuid, body: body, mentions: ranges }
  end

  def post_note(payload, path: @path, token: @author_token, expected: :created)
    post "#{path}/notes", params: payload, headers: bearer(token), as: :json
    assert_response expected
    response.parsed_body.fetch("entry") if %i[created ok].include?(expected)
  end

  def post_public_reply(body)
    post "#{@path}/messages", params: { client_message_id: SecureRandom.uuid, body: body },
      headers: bearer(@author_token), as: :json
    assert_response :created
    response.parsed_body.fetch("message")
  end

  def timeline(token: @author_token, **query)
    get "#{@path}/timeline", params: query, headers: bearer(token)
    assert_response :ok
    response.parsed_body
  end

  def customer_state(conversation)
    conversation.attributes.slice("status", "assignee_id", "updated_at", "last_customer_message_at",
      "last_customer_message_position", "legacy_read_position", "customer_read_reply_position")
  end

  def with_customer_reply_mailer
    settings = {
      "HELPDESK_CUSTOMER_REPLY_ORIGIN" => "https://helpdesk.example.test",
      "HELPDESK_SMTP_HOST" => "smtp.example.test",
      "HELPDESK_SMTP_FROM" => "helpdesk@example.test"
    }
    previous = ENV.to_h.slice(*settings.keys)
    ENV.update(settings)
    yield
  ensure
    settings.each_key { |name| ENV[name] = previous[name] }
  end
end
