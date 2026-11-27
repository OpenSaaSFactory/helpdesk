class OutboxEvent < ApplicationRecord
  belongs_to :workspace
  belongs_to :conversation, optional: true
  belongs_to :message, optional: true
  has_many :agent_notifications

  validates :event_type, presence: true
  validates :conversation, presence: true, unless: -> { event_type.to_s.start_with?("workspace.") }

  def self.record_workspace!(workspace_id:, type:)
    create!(workspace_id: workspace_id, event_type: type, payload: {})
  end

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
