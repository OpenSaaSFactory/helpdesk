class MessageAttachments
  def self.lock_drafts!(conversation, ids, access)
    return [] if ids.empty?

    unless access && access.workspace_id == conversation.workspace_id && access.inbox_id == conversation.inbox_id
      raise ActiveRecord::RecordNotFound
    end

    files = access.owner_scope.draft.where(id: ids, inbox_id: conversation.inbox_id, state: "ready")
      .where(conversation_id: [nil, conversation.id]).where(expires_at: Time.current..).order(:id).lock.index_by(&:id)

    if files.size != ids.size || files.values.any? { |file| !file.expires_at.future? }
      raise PersistConversationMessage::InvalidInput, "이 상담에 첨부할 수 없는 파일이 있습니다. 다시 올려 주세요."
    end
    if files.values.sum(&:byte_size) > ConversationAttachment::MESSAGE_LIMIT
      raise PersistConversationMessage::InvalidInput, "메시지당 첨부파일 합계는 25 MiB 이하여야 합니다."
    end

    files.values_at(*ids)
  end

  def self.link!(message, attachments)
    attachments.each_with_index do |attachment, index|
      attachment.update!(message: message, conversation_id: message.conversation_id, position: index + 1)
    end
  end
end
