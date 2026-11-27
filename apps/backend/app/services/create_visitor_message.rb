class CreateVisitorMessage
  InvalidInput = PersistConversationMessage::InvalidInput
  ExpiredSession = Class.new(StandardError)
  Conflict = PersistConversationMessage::Conflict

  def self.call(visitor_session:, client_message_id:, body:, conversation_id: nil, attachment_ids: [])
    new(visitor_session:, client_message_id:, body:, conversation_id:, attachment_ids:).call
  end

  def initialize(visitor_session:, client_message_id:, body:, conversation_id:, attachment_ids:)
    @visitor_session = visitor_session
    @client_message_id = client_message_id
    @body = body
    @conversation_id = conversation_id
    @attachment_ids = attachment_ids
  end

  def call
    PersistConversationMessage.validate!(client_message_id: @client_message_id, body: @body, attachment_ids: @attachment_ids)

    # Serialize the first conversation and repeated sends for this visitor.
    @visitor_session.with_lock(requires_new: true) do
      raise ExpiredSession unless @visitor_session.active?

      ConversationRouting.synchronize(@visitor_session.workspace_id) do
        conversation = if @visitor_session.member?
          MemberConversation.for_message!(
            @visitor_session, conversation_id: @conversation_id, client_message_id: @client_message_id
          )
        else
          anonymous_conversation
        end
        PersistConversationMessage.call(
          conversation:, client_message_id: @client_message_id, body: @body, attachment_ids: @attachment_ids,
          attachment_access: ConversationAttachmentAccess.for_conversation(@visitor_session, conversation, "visitor")
        )
      end
    end
  end

  private

  def anonymous_conversation
    conversation = @visitor_session.conversation
    unless @conversation_id.nil? || (@conversation_id.is_a?(String) && @conversation_id.downcase == conversation&.id)
      raise ActiveRecord::RecordNotFound
    end
    return conversation if conversation

    contact = @visitor_session.contact
    unless contact
      contact = Contact.create!(workspace_id: @visitor_session.workspace_id)
      @visitor_session.update!(contact: contact)
    end
    @visitor_session.create_conversation!(
      workspace_id: @visitor_session.workspace_id, inbox_id: @visitor_session.inbox_id, contact: contact
    )
  end
end
