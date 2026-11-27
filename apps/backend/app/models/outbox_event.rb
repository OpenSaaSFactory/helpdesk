class OutboxEvent < ApplicationRecord
  belongs_to :workspace
  belongs_to :conversation
  belongs_to :message, optional: true
  has_many :agent_notifications

  validates :event_type, presence: true

  def self.record!(conversation:, type:, message: nil, payload: {}, notification_kind: nil)
    payload = payload.merge(conversation_id: conversation.id)
    payload[:message_id] = message.id if message
    event = create!(
      workspace_id: conversation.workspace_id,
      conversation: conversation,
      message: message,
      event_type: type,
      payload: payload
    )
    AgentNotification.record!(event, kind: notification_kind, assignee_id: conversation.assignee_id) if notification_kind
    event
  end
end
