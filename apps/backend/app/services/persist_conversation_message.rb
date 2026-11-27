class PersistConversationMessage
  UUID_PATTERN = /\A[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\z/i
  Result = Data.define(:message, :created)
  InvalidInput = Class.new(StandardError)
  Conflict = Class.new(StandardError)

  def self.validate!(client_message_id:, body:, attachment_ids: [])
    unless client_message_id.is_a?(String) && client_message_id.ascii_only? && UUID_PATTERN.match?(client_message_id)
      raise InvalidInput, "client_message_id must be a UUID"
    end
    unless attachment_ids.is_a?(Array) && attachment_ids.size <= ConversationAttachment::MAX_COUNT && attachment_ids.all? { |id|
      id.is_a?(String) && id.ascii_only? && UUID_PATTERN.match?(id)
    } && attachment_ids.map(&:downcase).uniq.size == attachment_ids.size
      raise InvalidInput, "Select up to five distinct attachment IDs."
    end
    unless body.is_a?(String) && body.valid_encoding? && (body.present? || attachment_ids.any?) &&
        body.length <= Message::MAX_BODY_LENGTH && !body.include?("\0")
      raise InvalidInput, "Provide text up to #{Message::MAX_BODY_LENGTH} characters or a file attachment."
    end
  end

  def self.call(conversation:, client_message_id:, body:, agent: nil, attachment_ids: [], attachment_access: nil)
    validate!(client_message_id:, body:, attachment_ids:)
    ids = attachment_ids.map(&:downcase)
    body = "" if body.blank?

    ConversationRouting.synchronize(conversation.workspace_id) do
      persist_locked(conversation, client_message_id, body, agent, ids, attachment_access)
    end
  end

  def self.persist_locked(conversation, client_message_id, body, agent, ids, attachment_access)
    conversation.with_lock do
      sender = agent ? "agent" : "visitor"
      messages = conversation.messages.where(sender_type: sender, sender_user_id: agent&.id)
      existing = messages.find_by(client_message_id: client_message_id)
      if existing
        saved_ids = existing.attachment_count.positive? ? existing.attachments.map(&:id) : []
        unless existing.body == body && saved_ids == ids
          raise Conflict, "The client message ID already identifies different text or attachments."
        end

        Result.new(message: existing, created: false)
      else
        notification_kind = AgentNotification.customer_kind(conversation) if sender == "visitor"
        attachments = MessageAttachments.lock_drafts!(conversation, ids, attachment_access)
        position = conversation.messages.maximum(:position).to_i + 1
        message = messages.create!(
          workspace_id: conversation.workspace_id, client_message_id:, body:, position:, attachment_count: attachments.size
        )
        MessageAttachments.link!(message, attachments)
        activity = { status: :open, updated_at: message.created_at }
        activity.merge!(ConversationRouting.public_message_changes(conversation, sender: sender, now: message.created_at))
        if sender == "visitor"
          activity.merge!(last_customer_message_at: message.created_at, last_customer_message_position: message.position)
        end
        conversation.update!(activity)
        if conversation.saved_change_to_assignee_id?
          ConversationTimelineEntry.record_assignment!(conversation, nil)
        end
        event = OutboxEvent.record!(conversation: conversation, type: "message.created", message: message, notification_kind: notification_kind)
        CustomerReplyDelivery.record!(conversation, event, message) if sender == "agent"
        Result.new(message: message, created: true)
      end
    end
  end
  private_class_method :persist_locked
end
