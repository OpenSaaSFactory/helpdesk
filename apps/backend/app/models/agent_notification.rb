class AgentNotification < ApplicationRecord
  belongs_to :workspace
  belongs_to :conversation
  belongs_to :membership
  belongs_to :outbox_event
  belongs_to :timeline_entry, class_name: "ConversationTimelineEntry", optional: true

  scope :unread, -> { where(read_at: nil) }

  def self.customer_kind(conversation)
    return "conversation_reopened" if conversation.resolved?
    return "conversation_started" if conversation.last_customer_message_position.to_i.zero?

    "customer_message" if conversation.assignee_id || (conversation.team_id && conversation.snoozed_until)
  end

  # Called in the same transaction as the state change and outbox event, so
  # later assignment or membership changes cannot redirect an earlier alert.
  def self.record!(event, kind:, assignee_id:)
    members = Membership.where(workspace_id: event.workspace_id)
    if assignee_id
      members = members.where(user_id: assignee_id)
    elsif event.conversation.team_id
      members = members.where(id: TeamMembership.where(team_id: event.conversation.team_id).select(:membership_id))
    end
    recipients = members.order(:id).lock("FOR KEY SHARE").pluck(:id)
    record_for_memberships!(event, kind: kind, membership_ids: recipients)
  end

  def self.record_mentions!(event, timeline_entry:, membership_ids:)
    record_for_memberships!(
      event, kind: "conversation_mentioned", membership_ids: membership_ids, timeline_entry_id: timeline_entry.id
    )
  end

  def self.record_for_memberships!(event, kind:, membership_ids:, timeline_entry_id: nil)
    return if membership_ids.empty?

    insert_all!(membership_ids.map do |membership_id|
      {
        workspace_id: event.workspace_id, conversation_id: event.conversation_id, outbox_event_id: event.id,
        membership_id: membership_id, kind: kind, timeline_entry_id: timeline_entry_id,
        created_at: event.created_at, updated_at: event.created_at
      }
    end)
  end
  private_class_method :record_for_memberships!
end
