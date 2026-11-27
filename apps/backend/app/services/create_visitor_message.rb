class CreateVisitorMessage
  InvalidInput = PersistConversationMessage::InvalidInput
  ExpiredSession = Class.new(StandardError)
  Conflict = PersistConversationMessage::Conflict

  def self.call(visitor_session:, client_message_id:, body:)
    new(visitor_session:, client_message_id:, body:).call
  end

  def initialize(visitor_session:, client_message_id:, body:)
    @visitor_session = visitor_session
    @client_message_id = client_message_id
    @body = body
  end

  def call
    PersistConversationMessage.validate!(client_message_id: @client_message_id, body: @body)

    # Serialize the first conversation and repeated sends for this visitor.
    @visitor_session.with_lock(requires_new: true) do
      raise ExpiredSession if @visitor_session.expires_at <= Time.current

      conversation = @visitor_session.conversation || @visitor_session.create_conversation!(
        workspace_id: @visitor_session.workspace_id,
        inbox_id: @visitor_session.inbox_id
      )
      PersistConversationMessage.call(conversation: conversation, client_message_id: @client_message_id, body: @body)
    end
  end
end
