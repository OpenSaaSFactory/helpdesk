class MemberConversation
  OpenConversation = Class.new(StandardError)

  def self.preferred(contact:, inbox_id:)
    conversations = contact.conversations.where(workspace_id: contact.workspace_id, inbox_id: inbox_id)
    recent = conversations.order(updated_at: :desc, id: :desc)
    recent.where(status: :open).first || recent.first
  end

  def self.find!(visitor_session, conversation_id)
    raise ActiveRecord::RecordNotFound unless visitor_session.member?
    unless conversation_id.is_a?(String) && conversation_id.ascii_only? &&
        PersistConversationMessage::UUID_PATTERN.match?(conversation_id)
      raise ActiveRecord::RecordNotFound
    end

    visitor_session.contact.conversations.find_by!(
      id: conversation_id, workspace_id: visitor_session.workspace_id, inbox_id: visitor_session.inbox_id
    )
  end

  def self.current(visitor_session)
    with_active_member(visitor_session) do
      selected = visitor_session.current_conversation || preferred(
        contact: visitor_session.contact, inbox_id: visitor_session.inbox_id
      )
      visitor_session.update!(current_conversation: selected) if selected && !visitor_session.current_conversation_id
      selected
    end
  end

  # Called in the transaction that holds the visitor-session lock.
  def self.for_message!(visitor_session, conversation_id:, client_message_id:)
    contact = visitor_session.contact
    contact.with_lock do
      next find!(visitor_session, conversation_id) unless conversation_id.nil?

      previous = Message.where(
        conversation_id: contact.conversations.where(inbox_id: visitor_session.inbox_id).select(:id),
        workspace_id: visitor_session.workspace_id, sender_type: "visitor", client_message_id: client_message_id
      ).order(:created_at, :id).first
      next previous.conversation if previous
      next visitor_session.current_conversation if visitor_session.current_conversation_id

      thread = preferred(contact: contact, inbox_id: visitor_session.inbox_id) || create_thread!(visitor_session)
      visitor_session.update!(current_conversation: thread)
      thread
    end
  end

  def self.start!(visitor_session:, previous_conversation_id:)
    with_active_member(visitor_session) do
      visitor_session.contact.with_lock do
        previous = find!(visitor_session, previous_conversation_id)
        successor = visitor_session.contact.conversations.find_by(previous_conversation_id: previous.id)
        newly_created = successor.nil?
        if newly_created
          previous.lock!
          raise OpenConversation if previous.open?

          successor = create_thread!(visitor_session, previous_conversation: previous)
        end
        if newly_created || !visitor_session.current_conversation_id || visitor_session.current_conversation_id == previous.id
          visitor_session.update!(current_conversation: successor)
        end
        successor
      end
    end
  end

  def self.with_active_member(visitor_session)
    visitor_session.with_lock(requires_new: true) do
      raise CreateVisitorMessage::ExpiredSession unless visitor_session.active?
      raise ActiveRecord::RecordNotFound unless visitor_session.member?

      yield
    end
  end
  private_class_method :with_active_member

  def self.create_thread!(visitor_session, previous_conversation: nil)
    visitor_session.contact.conversations.create!(
      workspace_id: visitor_session.workspace_id, inbox_id: visitor_session.inbox_id,
      previous_conversation: previous_conversation
    )
  end
  private_class_method :create_thread!
end
