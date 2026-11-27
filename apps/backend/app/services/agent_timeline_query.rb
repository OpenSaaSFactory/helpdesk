class AgentTimelineQuery
  InvalidFilters = Class.new(StandardError)
  Result = Data.define(:entries, :previous_cursor, :next_cursor)

  def initialize(conversation)
    @conversation = conversation
    @context = [conversation.workspace_id, conversation.id]
  end

  def page(query, limit:)
    anchors = query.keys.intersection(%w[cursor around around_message])
    raise InvalidFilters, "Provide one of cursor, around, or around_message." if anchors.length > 1

    if query.key?("around")
      around(query["around"], limit, kind: :note)
    elsif query.key?("around_message")
      around(query["around_message"], limit, kind: :message)
    elsif query.key?("cursor")
      direction, anchor = verify_cursor(query["cursor"])
      from_cursor(anchor, direction, limit)
    else
      records = fetch(nil, :desc, limit + 1)
      result(records.first(limit).reverse, older: records.size > limit, newer: false)
    end
  end

  private

  def around(id, limit, kind:)
    unless id.is_a?(String) && id.ascii_only? && PersistConversationMessage::UUID_PATTERN.match?(id)
      raise InvalidFilters, "The anchor must be a timeline entry ID."
    end

    record = if kind == :note
      @conversation.timeline_entries.find_by!(id: id, kind: "internal_note")
    else
      @conversation.messages.includes(:sender_user).find(id)
    end
    anchor = sort_key(record)
    older = fetch(anchor, :desc, limit)
    newer = fetch(anchor, :asc, limit)
    older_count = [limit / 2, older.size].min
    newer_count = [limit - 1 - older_count, newer.size].min
    older_count = [limit - 1 - newer_count, older.size].min
    records = older.first(older_count).reverse + [record] + newer.first(newer_count)
    result(records, older: older.size > older_count, newer: newer.size > newer_count)
  end

  def from_cursor(anchor, direction, limit)
    records = fetch(anchor, direction, limit + 1)
    selected = records.first(limit)
    if direction == :desc
      result(selected.reverse, older: records.size > limit, newer: true)
    else
      result(selected, older: true, newer: records.size > limit)
    end
  end

  def fetch(anchor, direction, limit)
    sources = [@conversation.messages.includes(:sender_user, :attachments), @conversation.timeline_entries]
    records = sources.each_with_index.flat_map do |scope, source|
      if anchor
        created_at, id, anchor_source = anchor
        # The final sort key breaks a timestamp/UUID tie across the two tables.
        comparison = direction == :asc ? ">" : "<"
        if (direction == :asc && source > anchor_source) || (direction == :desc && source < anchor_source)
          comparison += "="
        end
        scope = scope.where("(created_at, id) #{comparison} (?, ?)", created_at, id)
      end

      scope.order(created_at: direction, id: direction).limit(limit).to_a
    end
    records.sort_by! { |record| sort_key(record) }
    records.reverse! if direction == :desc
    records.first(limit)
  end

  def sort_key(record)
    [record.created_at, record.id, record.is_a?(Message) ? 0 : 1]
  end

  def result(records, older:, newer:)
    previous_cursor = encode_cursor(records.first, :desc) if older && records.first
    next_cursor = encode_cursor(records.last, :asc) if newer && records.last
    Result.new(entries: records, previous_cursor: previous_cursor, next_cursor: next_cursor)
  end

  def encode_cursor(record, direction)
    time, id, source = sort_key(record)
    cursor_verifier.generate([@context, direction.to_s, time.iso8601(6), id, source])
  end

  def verify_cursor(cursor)
    if cursor.is_a?(String) && cursor.bytesize <= 1_024
      value = cursor_verifier.verified(cursor)
      if value.is_a?(Array) && value[0] == @context && %w[asc desc].include?(value[1])
        return [value[1].to_sym, [Time.iso8601(value[2]), value[3], value[4]]]
      end
    end

    raise InvalidFilters, "cursor must belong to this conversation timeline."
  end

  def cursor_verifier
    Rails.application.message_verifier("agent-timeline-cursor")
  end
end
