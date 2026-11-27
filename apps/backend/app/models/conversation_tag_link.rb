class ConversationTagLink < ApplicationRecord
  self.primary_key = [:conversation_id, :conversation_tag_id]

  belongs_to :conversation
  belongs_to :conversation_tag
end
