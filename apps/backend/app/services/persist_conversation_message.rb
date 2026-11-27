class PersistConversationMessage
  UUID_PATTERN = /\A[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\z/i
  Result = Data.define(:message, :created)
  InvalidInput = Class.new(StandardError)
  Conflict = Class.new(StandardError)

  def self.validate!(client_message_id:, body:)
    unless client_message_id.is_a?(String) && client_message_id.ascii_only? && UUID_PATTERN.match?(client_message_id)
      raise InvalidInput, "client_message_id must be a UUID"
    end
    unless body.is_a?(String) && body.valid_encoding? && body.present? &&
        body.length <= Message::MAX_BODY_LENGTH && !body.include?("\0")
      raise InvalidInput, "body must contain 1 to #{Message::MAX_BODY_LENGTH} characters of text"
    end
  end

  def self.call(conversation:, client_message_id:, body:, agent: nil)
    validate!(client_message_id: client_message_id, body: body)

    conversation.with_lock do
      sender = agent ? "agent" : "visitor"
      messages = conversation.messages.where(sender_type: sender, sender_user_id: agent&.id)
      existing = messages.find_by(client_message_id: client_message_id)
      if existing
        raise Conflict, "The client message ID already identifies a different body" unless existing.body == body

        Result.new(message: existing, created: false)
      else
        notification_kind = AgentNotification.customer_kind(conversation) if sender == "visitor"
        position = conversation.messages.maximum(:position).to_i + 1
        message = messages.create!(
          workspace_id: conversation.workspace_id, client_message_id: client_message_id, body: body, position: position
        )
        activity = { status: :open, updated_at: message.created_at }
        if sender == "visitor"
          activity.merge!(last_customer_message_at: message.created_at, last_customer_message_position: message.position)
        end
        conversation.update!(activity)
        event = OutboxEvent.record!(conversation: conversation, type: "message.created", message: message, notification_kind: notification_kind)
        CustomerReplyDelivery.record!(conversation, event, message) if sender == "agent"
        Result.new(message: message, created: true)
      end
    end
  end
end
