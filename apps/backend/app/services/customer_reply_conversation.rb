class CustomerReplyConversation
  def self.find!(session, id)
    return MemberConversation.find!(session, id) if session.member?

    conversation = session.conversation
    return conversation if conversation && conversation.id == id.to_s.downcase

    raise ActiveRecord::RecordNotFound
  end
end
