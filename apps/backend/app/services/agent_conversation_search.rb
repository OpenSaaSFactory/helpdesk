require "digest"

class AgentConversationSearch
  UUID = PersistConversationMessage::UUID_PATTERN

  def initialize(workspace_id, query)
    @workspace_id = workspace_id
    @term = normalized_term(query.fetch("search_query", ""))
    @tag_ids = tag_ids(query.fetch("tag_ids", []))
  end

  def cursor_scope
    Digest::SHA256.hexdigest([@term, *@tag_ids].join("\0")) if @term.present? || @tag_ids.any?
  end

  def filter(scope)
    if @tag_ids.any?
      links = ConversationTagLink.where(workspace_id: @workspace_id, conversation_tag_id: @tag_ids)
        .group(:conversation_id).having("COUNT(*) = ?", @tag_ids.length).select(:conversation_id)
      scope = scope.where(id: links)
    end
    return scope if @term.empty?

    messages = matching(Message, :body).where("messages.conversation_id = conversations.id")
    contacts = matching(Contact, :name).where("contacts.id = conversations.contact_id")
    scope.where(messages.arel.exists.or(contacts.arel.exists))
  end

  def matches_for(conversations)
    return {} if @term.empty? || conversations.empty?

    matching(Message, :body).where(conversation_id: conversations.map(&:id))
      .select("DISTINCT ON (conversation_id) conversation_id, id, body")
      .order(:conversation_id, position: :desc, id: :desc).to_h do |message|
        [message.conversation_id, { message_id: message.id, excerpt: excerpt(message.body) }]
      end
  end

  private

  def normalized_term(value)
    unless value.is_a?(String) && value.valid_encoding? && !value.include?("\0")
      raise AgentInboxQuery::InvalidFilters, "Provide a text search query."
    end

    term = value.unicode_normalize(:nfc).gsub(/\A[[:space:]]+|[[:space:]]+\z/, "")
    unless term.empty? || term.length.between?(2, 120)
      raise AgentInboxQuery::InvalidFilters, "Search queries must have between 2 and 120 characters."
    end

    term.downcase
  end

  def tag_ids(values)
    unless values.is_a?(Array) && values.all? { |id| id.is_a?(String) && id.ascii_only? && UUID.match?(id) }
      raise AgentInboxQuery::InvalidFilters, "tag_ids must contain valid workspace tag IDs."
    end

    ids = values.map(&:downcase).uniq.sort
    unless ids.empty? || ConversationTag.where(workspace_id: @workspace_id, id: ids).count == ids.size
      raise AgentInboxQuery::InvalidFilters, "tag_ids must belong to this workspace."
    end

    ids
  end

  def matching(model, attribute)
    table = model.arel_table
    normalized = Arel::Nodes::NamedFunction.new("normalize", [table[attribute]])
    folded = Arel::Nodes::NamedFunction.new("lower", [normalized])
    pattern = "%#{model.sanitize_sql_like(@term)}%"
    bind = ActiveRecord::Relation::QueryAttribute.new("search_query", pattern, ActiveRecord::Type::String.new)
    model.where(workspace_id: @workspace_id).where(folded.matches(Arel::Nodes::BindParam.new(bind), "\\", true))
  end

  def excerpt(body)
    text = body.unicode_normalize(:nfc)
    matched = /#{Regexp.escape(@term)}/i.match(text)
    left = [0, (matched&.begin(0) || 0) - 28].max
    right = [text.length, (matched&.end(0) || 30) + 44].min
    "#{'…' if left.positive?}#{text[left...right]}#{'…' if right < text.length}"
  end
end
