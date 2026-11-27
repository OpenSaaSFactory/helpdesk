require "time"

module ConversationRouting
  InvalidChange = Class.new(StandardError)
  FIELDS = %w[status assignee_id team_id snoozed_until].freeze
  UUID = /\A[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\z/i
  OFFSET_TIME = /\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?(?:Z|[+-]\d{2}:\d{2})\z/

  # Capacity is shared by all teams in a workspace. Acquire this lock before
  # changing conversation state or taking a write lock on any candidate.
  def self.synchronize(workspace_id)
    ApplicationRecord.transaction do
      connection = ApplicationRecord.connection
      key = connection.quote("helpdesk.conversation_routing:#{workspace_id.downcase}")
      connection.execute("SELECT pg_advisory_xact_lock(hashtextextended(#{key}, 0))")
      yield
    end
  end

  def self.public_message_changes(conversation, sender:, now: Time.current)
    changes = cleared_snooze
    if conversation.team_id && conversation.resolved?
      current_team = conversation.team
      if !current_team.active?
        changes.merge!(team_id: nil, team_entered_at: nil, assignee_id: nil)
      elsif conversation.assignee_id && !current_team.includes_user?(conversation.assignee_id)
        changes.merge!(assignee_id: nil, team_entered_at: now)
      end
    elsif sender == "visitor" && conversation.last_customer_message_position.to_i.zero? && !conversation.team_id && !conversation.assignee_id
      if (default_team_id = conversation.inbox.default_team_id)
        changes.merge!(team_id: default_team_id, team_entered_at: now)
      end
    end
    if conversation.snoozed_until && conversation.team_id && !conversation.assignee_id
      changes[:team_entered_at] = now
    end
    changes
  end

  def self.update!(conversation, actor:, changes:, now: Time.current)
    values = changes.slice(*FIELDS)
    raise InvalidChange, "Provide status, assignee_id, team_id or snoozed_until." if values.empty?

    status = values.fetch("status", conversation.status)
    raise InvalidChange, "status must be open or resolved." unless Conversation.statuses.key?(status)

    team = selected_team(conversation, values, status)
    assignee_id = selected_assignee(conversation, values, team)
    attributes = { status: status, team: team, assignee_id: assignee_id }

    if values.key?("snoozed_until")
      snoozed_until = parse_snooze(values["snoozed_until"], status, now)
      if snoozed_until != conversation.snoozed_until
        attributes.merge!(snoozed_until: snoozed_until, snooze_reservation_id: snoozed_until && SecureRandom.uuid)
      end
    elsif status == "resolved"
      attributes.merge!(cleared_snooze)
    end

    left_assignee = conversation.assignee_id && !assignee_id
    left_snooze = conversation.snoozed_until && attributes.key?(:snoozed_until) && !attributes[:snoozed_until]
    if team&.id != conversation.team_id || (team && !assignee_id && (left_assignee || left_snooze))
      attributes[:team_entered_at] = team && now
    end
    conversation.update!(attributes)

    if conversation.saved_changes?
      kind = "conversation_assigned" if conversation.saved_change_to_assignee_id? && assignee_id && assignee_id != actor.id
      if !assignee_id && status == "open" && !conversation.snoozed_until && team &&
          (conversation.saved_change_to_team_id? || conversation.saved_change_to_assignee_id?)
        kind = "conversation_routed"
      end
      record_change!(conversation, actor: actor, kind: kind, public_change: conversation.saved_change_to_status?)
    end
    conversation
  end

  def self.record_change!(conversation, actor: nil, kind: nil, public_change: false)
    if conversation.saved_change_to_assignee_id?
      ConversationTimelineEntry.record_assignment!(conversation, actor)
    end
    OutboxEvent.record!(conversation: conversation, type: "conversation.changed", notification_kind: kind,
      payload: public_change ? {} : { agent_only: true })
  end

  def self.clear_due!(workspace_id:, conversation_id:, reservation_id:, now: Time.current)
    synchronize(workspace_id) do
      conversation = Conversation.lock.find_by(workspace_id: workspace_id, id: conversation_id,
        status: :open, snooze_reservation_id: reservation_id)
      next unless conversation&.snoozed_until && conversation.snoozed_until <= now

      changes = cleared_snooze
      changes[:team_entered_at] = now if conversation.team_id && !conversation.assignee_id
      conversation.update!(changes)
      record_change!(conversation, kind: "conversation_unsnoozed")
    end
  end

  def self.cleared_snooze
    { snoozed_until: nil, snooze_reservation_id: nil }
  end

  def self.selected_team(conversation, values, status)
    unless values.key?("team_id")
      team = conversation.team
      return if team && status == "open" && !team.active?

      return team
    end

    value = values.fetch("team_id")
    return if value.nil?

    team = Team.active.find_by(id: value, workspace_id: conversation.workspace_id) if uuid?(value)
    team || raise(InvalidChange, "team_id must identify an active team in this workspace.")
  end

  def self.selected_assignee(conversation, values, team)
    if values.key?("assignee_id")
      value = values.fetch("assignee_id")
      return if value.nil?

      member = Membership.where(workspace_id: conversation.workspace_id, user_id: value).lock("FOR KEY SHARE").take if uuid?(value)
      unless member && (!team || team.includes_user?(member.user_id))
        raise InvalidChange, "assignee_id must identify a member eligible for this conversation."
      end
      return member.user_id
    end

    current = conversation.assignee_id
    return current if current.nil?
    return unless team || conversation.team_id.nil? || values.key?("team_id")
    return if team && !team.includes_user?(current)

    current
  end

  def self.parse_snooze(value, status, now)
    return if value.nil?

    timestamp = Time.iso8601(value).utc if value.is_a?(String) && OFFSET_TIME.match?(value)
    unless status == "open" && timestamp && timestamp > now
      raise InvalidChange, "snoozed_until must be a future date with an explicit UTC offset for an open conversation."
    end

    timestamp
  rescue ArgumentError
    raise InvalidChange, "Provide a valid snooze date with an explicit UTC offset."
  end

  def self.uuid?(value)
    value.is_a?(String) && value.ascii_only? && UUID.match?(value)
  end

  private_class_method :selected_team, :selected_assignee, :parse_snooze
end
