module Api
  module V1
    class SavedRepliesController < BaseController
      Conflict = Class.new(StandardError)
      FIELDS = %w[name shortcut body].freeze

      rescue_from Conflict, with: :render_conflict
      rescue_from ActiveRecord::RecordNotUnique, with: :render_duplicate
      rescue_from ActiveRecord::RecordInvalid, with: :render_validation_errors

      def index
        membership = require_membership!
        include_archived = request.query_parameters.fetch("include_archived", "false")
        unless %w[true false].include?(include_archived)
          raise InvalidRequest, "include_archived must be true or false."
        end
        require_admin!(membership) if include_archived == "true"

        query = normalize_text(request.query_parameters.fetch("q", ""), "q")
        raise InvalidRequest, "Search queries may contain up to 120 characters." if query.length > 120

        scope = SavedReply.where(workspace_id: membership.workspace_id)
        scope = scope.where(archived_at: nil) if include_archived == "false"
        records, next_cursor = list_page(scope, query, include_archived, membership)
        render json: { saved_replies: records.map { |reply| reply_json(reply) }, next_cursor: next_cursor }
      end

      def create
        reply = SavedReply.transaction do
          membership = require_membership!(lock: true)
          require_admin!(membership)
          SavedReply.create!(workspace_id: membership.workspace_id, **attributes(json_parameters, required: true))
        end
        render json: { saved_reply: reply_json(reply) }, status: :created
      end

      def show
        membership = require_membership!
        require_admin!(membership)
        reply = SavedReply.find_by!(workspace_id: membership.workspace_id, id: path_id!(:saved_reply_id))
        render json: { saved_reply: reply_json(reply) }
      end

      def update
        reply = SavedReply.transaction do
          membership = require_membership!(lock: true)
          require_admin!(membership)
          payload = json_parameters
          version = payload["version"]
          unless version.is_a?(Integer) && version >= 0
            raise InvalidRequest, "Provide the saved reply version."
          end

          fields = attributes(payload, required: false)
          archive = payload.key?("archived")
          if archive ? payload["archived"] != true || fields.present? : fields.empty?
            raise InvalidRequest, "Provide fields to edit or archived: true."
          end

          saved_reply = SavedReply.lock.find_by!(workspace_id: membership.workspace_id, id: path_id!(:saved_reply_id))
          raise Conflict, "The saved reply changed. Reload the current version before editing." if version != saved_reply.lock_version
          raise Conflict, "The saved reply is archived." if saved_reply.archived_at?

          saved_reply.update!(archive ? { archived_at: Time.current } : fields)
          saved_reply
        end
        render json: { saved_reply: reply_json(reply) }
      end

      private

      def require_membership!(lock: false)
        session = AgentSession.authenticate(bearer_token) || raise(Unauthorized)
        scope = Membership.where(workspace_id: path_id!(:workspace_id), user_id: session.user_id)
        scope = scope.lock("FOR SHARE") if lock
        scope.first!
      end

      def require_admin!(membership)
        raise ActiveRecord::RecordNotFound unless membership.admin?
      end

      def attributes(payload, required:)
        payload = payload.slice(*FIELDS) unless required
        fields = {}
        FIELDS.each do |field|
          next unless required || payload.key?(field)

          value = payload[field]
          unless value.is_a?(String) && value.valid_encoding? && !value.include?("\0")
            raise InvalidRequest, "#{field} must be a string."
          end
          fields[field] = case field
          when "name" then normalize_text(value, field)
          when "shortcut" then normalize_text(value, field).downcase
          else value
          end
        end
        fields
      end

      def normalize_text(value, field)
        unless value.is_a?(String) && value.valid_encoding? && !value.include?("\0")
          raise InvalidRequest, "#{field} must be a string."
        end

        value.unicode_normalize(:nfc).gsub(/\A[[:space:]]+|[[:space:]]+\z/, "")
      end

      def list_page(scope, query, include_archived, membership)
        limit = page_size
        rank = "0"
        normalized_query = query.downcase
        unless normalized_query.empty?
          pattern = "%#{ActiveRecord::Base.sanitize_sql_like(normalized_query)}%"
          scope = scope.where("LOWER(name) LIKE :pattern OR shortcut LIKE :pattern", pattern: pattern)
          rank = SavedReply.sanitize_sql_array(["CASE WHEN shortcut = ? THEN 0 ELSE 1 END", normalized_query])
        end

        context = [membership.id, membership.workspace_id, include_archived, Digest::SHA256.hexdigest(normalized_query)]
        if request.query_parameters.key?("cursor")
          position = verify_cursor(request.query_parameters["cursor"], context)
          scope = scope.where("(#{rank}, name, id) > (?, ?, ?)", *position)
        end
        page = scope.order(Arel.sql(rank == "0" ? "name ASC, id ASC" : "#{rank} ASC, name ASC, id ASC")).limit(limit + 1).to_a
        records = page.first(limit)
        next_cursor = if page.size > limit
          final = records.last
          cursor_verifier.generate([context, final.shortcut == normalized_query || normalized_query.empty? ? 0 : 1, final.name, final.id])
        end
        [records, next_cursor]
      end

      def verify_cursor(cursor, context)
        value = cursor_verifier.verified(cursor) if cursor.is_a?(String) && cursor.bytesize <= 1_024
        return value.drop(1) if value.is_a?(Array) && value[0] == context

        raise InvalidRequest, "cursor must belong to this saved reply lookup."
      end

      def cursor_verifier
        Rails.application.message_verifier("saved-reply-cursor")
      end

      def reply_json(reply)
        {
          id: reply.id, name: reply.name, shortcut: reply.shortcut, body: reply.body,
          version: reply.lock_version, archived_at: reply.archived_at&.iso8601(6)
        }
      end

      def render_conflict(error)
        render_error(:conflict, "saved_reply_conflict", error.message)
      end

      def render_duplicate
        render_error(:conflict, "saved_reply_shortcut_taken", "This shortcut is already in use in the workspace.")
      end

      def render_validation_errors(error)
        render_error(:unprocessable_content, "invalid_request", error.record.errors.full_messages.to_sentence)
      end
    end
  end
end
