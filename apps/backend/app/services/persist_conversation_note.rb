class PersistConversationNote
  InvalidInput = Class.new(StandardError)
  Conflict = Class.new(StandardError)
  Result = Data.define(:entry, :created)
  UUID_PATTERN = PersistConversationMessage::UUID_PATTERN
  MENTION_FIELDS = %w[user_id start end].freeze

  def self.call(...)
    new(...).call
  end

  def initialize(conversation:, membership:, client_request_id:, body:, mentions:)
    @conversation = conversation
    @membership = membership
    @client_request_id = client_request_id
    @body = body
    @mentions = mentions
  end

  def call
    validate!
    @conversation.with_lock { persist! }
  end

  private

  def persist!
    requests = @conversation.timeline_entries.where(kind: "internal_note", author_user_id: @membership.user_id)
    existing = requests.find_by(client_request_id: @client_request_id)
    if existing
      saved_mentions = existing.details.fetch("mentions").map { |mention| mention.slice(*MENTION_FIELDS) }
      if existing.body != @body || saved_mentions != @mentions
        raise Conflict, "The client request ID already identifies a different internal note."
      end

      return Result.new(entry: existing, created: false)
    end

    mentions = mention_snapshots
    entry = requests.create!(
      workspace_id: @conversation.workspace_id, client_request_id: @client_request_id, body: @body,
      details: { author_name: @membership.user.email, mentions: mentions }
    )
    event = OutboxEvent.record!(conversation: @conversation, type: "conversation.timeline_changed")
    recipients = mentions.filter_map do |mention|
      mention["membership_id"] unless mention["membership_id"] == @membership.id
    end.uniq
    AgentNotification.record_mentions!(event, timeline_entry: entry, membership_ids: recipients)
    Result.new(entry: entry, created: true)
  end

  def validate!
    unless uuid?(@client_request_id)
      raise InvalidInput, "client_request_id must be a UUID."
    end
    unless @body.is_a?(String) && @body.valid_encoding? && @body.present? &&
        @body.length <= Message::MAX_BODY_LENGTH && !@body.include?("\0")
      raise InvalidInput, "body must contain 1 to #{Message::MAX_BODY_LENGTH} characters of text."
    end

    @utf16_body = @body.encode(Encoding::UTF_16LE)
    length = @utf16_body.bytesize / 2
    unless @mentions.is_a?(Array) && @mentions.size <= length
      raise InvalidInput, "mentions must be an array of selected workspace members and their text ranges."
    end

    @mentions = @mentions.map do |mention|
      unless mention.is_a?(Hash) && mention.keys.sort == MENTION_FIELDS.sort &&
          uuid?(mention["user_id"]) && mention["start"].is_a?(Integer) && mention["end"].is_a?(Integer) &&
          mention["start"] >= 0 && mention["end"] > mention["start"] && mention["end"] <= length
        raise InvalidInput, "Each mention must identify a workspace member and a valid text range."
      end

      mention.merge("user_id" => mention["user_id"].downcase)
    end.sort_by { |mention| mention["start"] }
    if @mentions.each_cons(2).any? { |first, second| first["end"] > second["start"] }
      raise InvalidInput, "Mention text ranges must not overlap."
    end
  end

  def mention_snapshots
    user_ids = @mentions.pluck("user_id").uniq
    members = Membership.where(workspace_id: @conversation.workspace_id, user_id: user_ids)
      .order(:id).lock("FOR KEY SHARE").includes(:user).index_by(&:user_id)
    unless members.size == user_ids.size
      raise InvalidInput, "Each mention must identify a current member of this workspace."
    end

    @mentions.map do |mention|
      member = members.fetch(mention.fetch("user_id"))
      name = member.user.email
      start = mention.fetch("start")
      length = mention.fetch("end") - start
      unless @utf16_body.byteslice(start * 2, length * 2) == "@#{name}".encode(Encoding::UTF_16LE)
        raise InvalidInput, "Each mention range must match the selected workspace member."
      end

      mention.merge("membership_id" => member.id, "name" => name)
    end
  end

  def uuid?(value)
    value.is_a?(String) && value.ascii_only? && UUID_PATTERN.match?(value)
  end
end
