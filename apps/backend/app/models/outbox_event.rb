class OutboxEvent < ApplicationRecord
  belongs_to :workspace
  belongs_to :conversation
  belongs_to :message, optional: true

  validates :event_type, presence: true

  def self.record!(conversation:, type:, message: nil)
    payload = { conversation_id: conversation.id }
    payload[:message_id] = message.id if message
    create!(
      workspace_id: conversation.workspace_id,
      conversation: conversation,
      message: message,
      event_type: type,
      payload: payload
    )
  end
end
