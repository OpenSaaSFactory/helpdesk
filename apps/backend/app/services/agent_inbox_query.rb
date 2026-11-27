class AgentInboxQuery
  InvalidFilters = Class.new(StandardError)
  Result = Data.define(:conversations, :next_cursor, :unread_conversation_count, :search_matches)

  ACTIVITY = "COALESCE(conversations.last_customer_message_at, conversations.created_at)".freeze
  READ_POSITION = "COALESCE(conversation_reads.last_read_position, conversations.legacy_read_position)".freeze
  HAS_UNREAD = "conversations.last_customer_message_position > #{READ_POSITION}".freeze

  def initialize(membership)
    @membership = membership
  end

  def page(query, limit:)
    view = query.fetch("view", "all")
    status = query["status"]
    unread = query.fetch("unread", "false")
    team = query["team_id"]
    unless %w[all mine unassigned].include?(view) && (status.nil? || %w[open snoozed resolved].include?(status)) &&
        %w[true false].include?(unread) && !query.key?("after")
      raise InvalidFilters, "Provide valid view, status, unread and cursor values for the inbox."
    end

    scope = inbox_scope
    scope = scope.where(assignee_id: @membership.user_id) if view == "mine"
    scope = scope.where(assignee_id: nil) if view == "unassigned"
    scope = case status
    when "open" then scope.where(status: :open, snoozed_until: nil)
    when "snoozed" then scope.where(status: :open).where.not(snoozed_until: nil)
    when "resolved" then scope.where(status: :resolved)
    else scope
    end
    if team == "none"
      scope = scope.where(team_id: nil)
    elsif team
      unless ConversationRouting.uuid?(team) && Team.exists?(workspace_id: @membership.workspace_id, id: team)
        raise InvalidFilters, "team_id must identify a team in this workspace or be none."
      end
      team = team.downcase
      scope = scope.where(team_id: team)
    elsif query.key?("team_id") && team == false
      raise InvalidFilters, "team_id must identify a team in this workspace or be none."
    end
    search = AgentConversationSearch.new(@membership.workspace_id, query)
    scope = search.filter(scope)
    unread_scope = scope.where(HAS_UNREAD)
    unread_count = unread_scope.count
    scope = unread_scope if unread == "true"

    context = [@membership.workspace_id, @membership.user_id, view, status, unread]
    context << ["team", team] if team
    context << search.cursor_scope if search.cursor_scope
    if query.key?("cursor")
      sort_time, id = verify_cursor(query["cursor"], context)
      scope = scope.where("(#{ACTIVITY}, conversations.id) < (?, ?)", sort_time, id)
    end

    records = with_read_details(scope).order(Arel.sql("#{ACTIVITY} DESC, conversations.id DESC")).limit(limit + 1).to_a
    next_cursor = encode_cursor(records.fetch(limit - 1), context) if records.size > limit
    conversations = records.first(limit)
    Result.new(conversations: conversations, next_cursor: next_cursor, unread_conversation_count: unread_count,
      search_matches: search.matches_for(conversations))
  end

  def find(id)
    with_read_details(inbox_scope).find(id)
  end

  private

  def inbox_scope
    joins = Conversation.sanitize_sql_array([<<~SQL, @membership.user_id])
      LEFT JOIN conversation_reads ON conversation_reads.workspace_id = conversations.workspace_id
        AND conversation_reads.conversation_id = conversations.id
        AND conversation_reads.user_id = ?
    SQL
    Conversation.where(workspace_id: @membership.workspace_id).joins(joins)
  end

  def with_read_details(scope)
    scope.includes(:contact, :inbox, :conversation_tags).select("conversations.*", Arel.sql(<<~SQL))
      (SELECT id FROM messages WHERE messages.conversation_id = conversations.id
        AND messages.position = #{READ_POSITION}) AS last_read_message_id,
      CASE WHEN #{HAS_UNREAD} THEN (
        SELECT COUNT(*) FROM messages WHERE messages.conversation_id = conversations.id
          AND messages.sender_type = 'visitor' AND messages.position > #{READ_POSITION}
      ) ELSE 0 END AS unread_count,
      (SELECT CASE WHEN messages.body = '' AND messages.attachment_count > 0 THEN '첨부파일' END
        FROM messages WHERE messages.conversation_id = conversations.id
        ORDER BY messages.position DESC LIMIT 1) AS last_message_preview
    SQL
  end

  def encode_cursor(record, context)
    time = record.last_customer_message_at || record.created_at
    cursor_verifier.generate([context, time.iso8601(6), record.id])
  end

  def verify_cursor(cursor, context)
    if cursor.is_a?(String) && cursor.bytesize <= 1_024
      value = cursor_verifier.verified(cursor)
      return [Time.iso8601(value[1]), value[2]] if value.is_a?(Array) && value[0] == context
    end

    raise InvalidFilters, "cursor must belong to this inbox view."
  end

  def cursor_verifier
    Rails.application.message_verifier("agent-inbox-cursor")
  end
end
