class EvaluateConversationRoutingJob
  include Sidekiq::Job

  BATCH_SIZE = 100

  sidekiq_options queue: :outbox, retry: false

  def self.waiting
    Conversation.where(team_id: Team.active.where(auto_assign: true).select(:id), status: :open, assignee_id: nil, snoozed_until: nil)
      .where.not(last_customer_message_at: nil)
  end

  def self.due(now)
    Conversation.where(snoozed_until: ..now).where.not(snooze_reservation_id: nil)
  end

  def perform
    now = Time.current
    self.class.due(now).order(:snoozed_until, :id).limit(BATCH_SIZE).pluck(:workspace_id, :id, :snooze_reservation_id)
      .each do |workspace_id, conversation_id, reservation_id|
      ConversationRouting.clear_due!(workspace_id: workspace_id, conversation_id: conversation_id, reservation_id: reservation_id, now: now)
    end

    self.class.waiting.distinct.pluck(:workspace_id).each do |workspace_id|
      ConversationRouting.synchronize(workspace_id) do
        assign_pending(workspace_id, Time.current)
      end
    end
  end

  private

  def assign_pending(workspace_id, now)
    inbox_ids = Inbox.where(workspace_id: workspace_id).select { |inbox| BusinessHours.new(inbox).open_at?(now) }.map(&:id)
    candidates = TeamMembership.joins(:team).where(workspace_id: workspace_id, auto_assign: true,
      teams: { archived_at: nil, auto_assign: true }).group_by(&:team_id)
    member_ids = candidates.values.flatten.map(&:membership_id)
    members = Membership.where(id: member_ids, workspace_id: workspace_id).where("routing_capacity > 0").order(:id).lock.index_by(&:id)
    return if members.empty?

    candidates.transform_values! { |entries| entries.filter_map { |entry| members[entry.membership_id] } }
    candidates.delete_if { |_team_id, entries| entries.empty? }
    active_counts = Conversation.where(workspace_id: workspace_id, status: :open, snoozed_until: nil, assignee_id: members.values.map(&:user_id))
      .group(:assignee_id).count

    pending = self.class.waiting.where(workspace_id: workspace_id, inbox_id: inbox_ids, team_id: candidates.keys)
    until candidates.empty?
      conversations = pending.where(team_id: candidates.keys).order(:team_entered_at, :id).limit(BATCH_SIZE).lock.to_a
      break if conversations.empty?

      conversations.each do |conversation|
        available = candidates[conversation.team_id]
        next unless available

        available.reject! { |member| active_counts.fetch(member.user_id, 0) >= member.routing_capacity }
        if available.empty?
          candidates.delete(conversation.team_id)
          next
        end
        member = available.min_by do |candidate|
          [active_counts.fetch(candidate.user_id, 0), candidate.last_auto_assigned_at&.to_f || -Float::INFINITY, candidate.user_id]
        end
        conversation.update!(assignee_id: member.user_id)
        member.update!(last_auto_assigned_at: Time.current)
        active_counts[member.user_id] = active_counts.fetch(member.user_id, 0) + 1
        ConversationRouting.record_change!(conversation, kind: "conversation_assigned")
      end
      break if conversations.length < BATCH_SIZE
    end
  end
end
