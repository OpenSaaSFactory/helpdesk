class ConversationAttachmentAccess
  Unauthorized = Class.new(StandardError)
  SENDER_CLASSES = { "agent" => AgentSession, "visitor" => VisitorSession, "return" => CustomerReplySession }.freeze

  attr_reader :workspace_id, :inbox_id, :conversation_id, :uploader_type, :uploader_id

  def self.for_upload(token:, audience:, workspace_id:, conversation_id:)
    session_type = SENDER_CLASSES[audience] || raise(Unauthorized)
    session = session_type.authenticate(token) || raise(Unauthorized)

    case session
    when AgentSession
      membership = Membership.find_by!(user_id: session.user_id, workspace_id: uuid!(workspace_id))
      conversation = Conversation.find_by!(workspace_id: membership.workspace_id, id: uuid!(conversation_id))
      for_conversation(session, conversation, "agent")
    when VisitorSession
      for_visitor(session, conversation_id)
    when CustomerReplySession
      session.with_active do |conversation|
        if conversation_id && conversation.id != uuid!(conversation_id)
          raise ActiveRecord::RecordNotFound
        end

        for_conversation(session, conversation, "return")
      end
    end
  end

  def self.can_read!(token, attachment_id)
    audience, session = SENDER_CLASSES.lazy.map { |key, type| [key, type.authenticate(token)] }.find { |_key, candidate| candidate }
    raise Unauthorized unless session

    attachment = ConversationAttachment.where(state: "ready").where.not(message_id: nil).find(attachment_id)
    conversation = attachment.conversation

    case audience
    when "agent"
      Membership.find_by!(user_id: session.user_id, workspace_id: conversation.workspace_id)
    when "visitor"
      unless for_visitor(session, conversation.id).conversation_id == conversation.id
        raise ActiveRecord::RecordNotFound
      end
    when "return"
      session.with_active do |authorized|
        raise ActiveRecord::RecordNotFound unless authorized.id == conversation.id
      end
    end

    attachment
  end

  def self.for_conversation(session, conversation, audience)
    new(conversation.workspace_id, conversation.inbox_id, conversation.id, audience, session.id)
  end

  def self.for_visitor(session, conversation_id)
    conversation = if session.member?
      conversation_id ? MemberConversation.find!(session, conversation_id) : MemberConversation.current(session)
    else
      session.conversation.tap do |current|
        raise ActiveRecord::RecordNotFound if conversation_id && current&.id != uuid!(conversation_id)
      end
    end
    new(session.workspace_id, session.inbox_id, conversation&.id, "visitor", session.id)
  end

  def self.uuid!(value)
    unless value.is_a?(String) && value.ascii_only? && PersistConversationMessage::UUID_PATTERN.match?(value)
      raise ActiveRecord::RecordNotFound
    end

    value.downcase
  end

  def initialize(workspace_id, inbox_id, conversation_id, uploader_type, uploader_id)
    @workspace_id = workspace_id
    @inbox_id = inbox_id
    @conversation_id = conversation_id
    @uploader_type = uploader_type
    @uploader_id = uploader_id
  end

  def owner_scope
    ConversationAttachment.where(workspace_id:, uploader_type:, uploader_id:)
  end
end
