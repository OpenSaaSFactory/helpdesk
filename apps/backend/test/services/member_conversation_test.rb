require "test_helper"

class MemberConversationTest < ActiveSupport::TestCase
  setup do
    @workspace = Workspace.create!(name: "Member support")
    @source = @workspace.identity_sources.create!(name: "Members", signing_key_ciphertext: "synthetic")
    @inbox = @workspace.inboxes.create!(name: "Website", identity_source: @source)
    @contact = @workspace.contacts.create!(identity_source: @source, external_member_id: "member-1")
  end

  test "a device without a current conversation pins the first thread when it appears" do
    first_device, = VisitorSession.issue_member!(inbox: @inbox, contact: @contact)
    second_device, = VisitorSession.issue_member!(inbox: @inbox, contact: @contact)
    assert_nil MemberConversation.current(second_device)
    assert_nil second_device.reload.current_conversation_id

    first = send_message(first_device)
    assert_equal first.conversation_id, MemberConversation.current(second_device).id
    assert_equal first.conversation_id, second_device.reload.current_conversation_id
  end

  test "replays with and without a known conversation stay on the original thread after renewal" do
    first_device, = VisitorSession.issue_member!(inbox: @inbox, contact: @contact)
    request_id = SecureRandom.uuid
    first = send_message(first_device, request_id: request_id)
    first.conversation.resolved!

    other_device, = VisitorSession.issue_member!(inbox: @inbox, contact: @contact)
    fresh = MemberConversation.start!(visitor_session: other_device, previous_conversation_id: first.conversation_id)
    renewed, = VisitorSession.issue_member!(inbox: @inbox, contact: @contact)
    assert_equal fresh.id, renewed.current_conversation_id
    assert_equal fresh.id, MemberConversation.start!(
      visitor_session: other_device, previous_conversation_id: first.conversation_id
    ).id

    assert_no_difference "Message.count" do
      assert_equal first.id, send_message(renewed, request_id: request_id).id
      assert_equal first.id, send_message(renewed, request_id: request_id, conversation_id: first.conversation_id).id
    end
    assert_equal fresh.id, renewed.reload.current_conversation_id
    assert_empty fresh.messages
    assert_equal 2, @contact.conversations.count

    fresh.resolved!
    latest = MemberConversation.start!(visitor_session: other_device, previous_conversation_id: fresh.id)
    assert_equal fresh.id, MemberConversation.start!(
      visitor_session: other_device, previous_conversation_id: first.conversation_id
    ).id
    assert_equal latest.id, other_device.reload.current_conversation_id
  end

  test "member reads and writes reject another contact or inbox even within the same workspace" do
    member, = VisitorSession.issue_member!(inbox: @inbox, contact: @contact)
    other_inbox = @workspace.inboxes.create!(name: "Other site", identity_source: @source)
    other_contact = @workspace.contacts.create!(identity_source: @source, external_member_id: "member-2")
    other_inbox_session, = VisitorSession.issue_member!(inbox: other_inbox, contact: @contact)
    other_contact_session, = VisitorSession.issue_member!(inbox: @inbox, contact: other_contact)

    [other_inbox_session, other_contact_session].each do |foreign_session|
      inaccessible = send_message(foreign_session).conversation_id
      assert_raises(ActiveRecord::RecordNotFound) { MemberConversation.find!(member, inaccessible) }
      assert_raises(ActiveRecord::RecordNotFound) { send_message(member, conversation_id: inaccessible) }
      assert_raises ActiveRecord::RecordNotFound do
        MemberConversation.start!(visitor_session: member, previous_conversation_id: inaccessible)
      end
    end
  end

  test "member sessions cannot write after revocation or inbox identity-source change" do
    member, token = VisitorSession.issue_member!(inbox: @inbox, contact: @contact)
    assert_equal member, VisitorSession.authenticate(token)

    member.revoke!
    assert_nil VisitorSession.authenticate(token)
    assert_raises(CreateVisitorMessage::ExpiredSession) { send_message(member) }
    assert_raises(CreateVisitorMessage::ExpiredSession) { MemberConversation.current(member) }

    member, token = VisitorSession.issue_member!(inbox: @inbox, contact: @contact)
    @inbox.update!(identity_source: nil)
    assert_nil VisitorSession.authenticate(token)
    assert_raises(CreateVisitorMessage::ExpiredSession) { send_message(member) }
  end

  test "anonymous contacts are created lazily and never linked to a member" do
    visitor, = VisitorSession.issue!(inbox: @inbox)
    assert_nil visitor.contact_id
    first = send_message(visitor)
    anonymous = visitor.reload.contact
    assert_not anonymous.member?
    assert_equal visitor.id, first.conversation.visitor_session_id
    assert_equal anonymous.id, first.conversation.contact_id
    assert_equal anonymous.id, send_message(visitor).conversation.contact_id
    assert_empty @contact.conversations
  end

  test "database scopes reject incompatible chat links" do
    member, = VisitorSession.issue_member!(inbox: @inbox, contact: @contact)
    foreign_inbox = @workspace.inboxes.create!(name: "Other website", identity_source: @source)
    foreign_member, = VisitorSession.issue_member!(inbox: foreign_inbox, contact: @contact)
    local_thread = send_message(member).conversation
    foreign_thread = send_message(foreign_member).conversation

    assert_raises ActiveRecord::InvalidForeignKey do
      VisitorSession.transaction(requires_new: true) { member.update!(current_conversation: foreign_thread) }
    end
    assert_raises ActiveRecord::InvalidForeignKey do
      Conversation.transaction(requires_new: true) { local_thread.update!(previous_conversation: foreign_thread) }
    end
  end

  private

  def send_message(session, request_id: SecureRandom.uuid, conversation_id: nil)
    CreateVisitorMessage.call(
      visitor_session: session, client_message_id: request_id, body: "Help", conversation_id: conversation_id
    ).message
  end
end
