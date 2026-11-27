class AgentNotification < ApplicationRecord
  belongs_to :workspace
  belongs_to :conversation
  belongs_to :membership
  belongs_to :outbox_event

  scope :unread, -> { where(read_at: nil) }

  def self.customer_kind(conversation)
    return "conversation_reopened" if conversation.resolved?
    return "conversation_started" if conversation.last_customer_message_position.to_i.zero?

    "customer_message" if conversation.assignee_id
  end

  # Called in the same transaction as the state change and outbox event, so
  # later assignment or membership changes cannot redirect an earlier alert.
  def self.record!(event, kind:, assignee_id:)
    members = Membership.where(workspace_id: event.workspace_id)
    members = members.where(user_id: assignee_id) if assignee_id
    recipients = members.order(:id).lock("FOR KEY SHARE").pluck(:id)
    return if recipients.empty?

    insert_all!(recipients.map do |membership_id|
      {
        workspace_id: event.workspace_id, conversation_id: event.conversation_id, outbox_event_id: event.id,
        membership_id: membership_id, kind: kind, created_at: event.created_at, updated_at: event.created_at
      }
    end)
  end
end
