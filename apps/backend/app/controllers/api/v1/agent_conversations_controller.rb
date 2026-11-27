module Api
  module V1
    class AgentConversationsController < BaseController
      rescue_from PersistConversationMessage::InvalidInput, with: :render_invalid_request
      rescue_from PersistConversationMessage::Conflict, with: :render_conflict
      rescue_from AgentInboxQuery::InvalidFilters, with: :render_invalid_request
      rescue_from ConversationRouting::InvalidChange, with: :render_invalid_request
      rescue_from AgentTimelineQuery::InvalidFilters, PersistConversationNote::InvalidInput, with: :render_invalid_request
      rescue_from PersistConversationNote::Conflict, with: :render_note_conflict

      def index
        query = request.query_parameters
        if query.keys.intersect?(%w[view status unread cursor team_id])
          result = AgentInboxQuery.new(membership_scope.first!).page(query, limit: page_size)
          return render json: inbox_result_json(result)
        end

        records, next_cursor = page(conversations.includes(:contact, :inbox))
        render json: { conversations: records.map { |conversation| conversation_json(conversation) }, next_cursor: next_cursor }
      end

      def show
        conversation = AgentInboxQuery.new(membership_scope.first!).find(path_id!(:conversation_id))
        render json: { conversation: inbox_conversation_json(conversation) }
      end

      def search
        membership = membership_scope.first!
        query = json_parameters.slice("view", "status", "unread", "team_id", "tag_ids", "search_query", "cursor", "after")
        if query.key?("unread")
          raise InvalidRequest, "unread must be a boolean." unless [true, false].include?(query["unread"])

          query["unread"] = query["unread"].to_s
        end
        result = AgentInboxQuery.new(membership).page(query, limit: page_size)
        render json: inbox_result_json(result)
      end

      def messages
        conversation = conversations.find(path_id!(:conversation_id))
        order = request.query_parameters["order"]
        raise InvalidRequest, "order must be position." if order && order != "position"

        records, next_cursor = page(conversation.messages.includes(:attachments), by: order == "position" ? :position : :created_at)
        render json: {
          messages: records.map { |message| order == "position" ? message_json(message).merge(position: message.position) : message_json(message) },
          next_cursor: next_cursor
        }
      end

      def timeline
        conversation = conversations.find(path_id!(:conversation_id))
        result = AgentTimelineQuery.new(conversation).page(request.query_parameters, limit: page_size)
        render json: {
          entries: result.entries.map { |record| timeline_entry_json(record) },
          previous_cursor: result.previous_cursor,
          next_cursor: result.next_cursor
        }
      end

      def create_note
        result = with_conversation_for_update do |conversation, membership|
          values = json_parameters
          PersistConversationNote.call(
            conversation: conversation, membership: membership, client_request_id: values["client_request_id"],
            body: values["body"], mentions: values.fetch("mentions", [])
          )
        end
        render json: { entry: result.entry.timeline_json }, status: result.created ? :created : :ok
      end

      def read
        result = with_conversation_for_update do |conversation, membership|
          message_id = json_field("message_id")
          unless message_id.is_a?(String) && UUID.match?(message_id)
            raise InvalidRequest, "message_id must identify a customer message in this conversation."
          end

          message = conversation.messages.find_by!(id: message_id, sender_type: "visitor")
          read_scope = ConversationRead.where(
            workspace_id: membership.workspace_id, conversation_id: conversation.id, user_id: membership.user_id
          )
          read = read_scope.first_or_initialize
          if message.position > (read.last_read_position || conversation.legacy_read_position)
            read.update!(last_read_position: message.position)
            OutboxEvent.create!(
              workspace_id: membership.workspace_id, conversation: conversation, event_type: "conversation.read_changed",
              payload: { conversation_id: conversation.id, user_id: membership.user_id }
            )
          end

          state = AgentInboxQuery.new(membership).find(conversation.id)
          { last_read_message_id: state.last_read_message_id, unread_count: state.unread_count }
        end
        render json: result
      end

      def customer
        scope = conversations
        conversation = scope.includes(:contact).find(path_id!(:conversation_id))
        contact = conversation.contact
        records, next_cursor = page(scope.where(contact_id: contact.id).includes(:inbox), by: :updated_at, direction: :desc)
        render json: {
          customer: {
            id: contact.id, name: contact.name, email: contact.email, phone: contact.phone,
            verified: contact.member?, external_member_id: contact.external_member_id
          },
          conversations: records.map do |record|
            {
              id: record.id, inbox_id: record.inbox_id, inbox_name: record.inbox.name, status: record.status,
              updated_at: record.updated_at.iso8601(6), created_at: record.created_at.iso8601(6)
            }
          end,
          next_cursor: next_cursor
        }
      end

      def create_message
        result = with_conversation_for_update(routing: true) do |conversation, membership|
          values = json_parameters
          session = AgentSession.authenticate(bearer_token) || raise(Unauthorized)
          PersistConversationMessage.call(
            conversation: conversation, agent: membership.user,
            client_message_id: values["client_message_id"], body: values["body"], attachment_ids: values.fetch("attachment_ids", []),
            attachment_access: ConversationAttachmentAccess.for_conversation(session, conversation, "agent")
          )
        end
        render json: { message: message_json(result.message) }, status: result.created ? :created : :ok
      end

      def update
        conversation = with_conversation_for_update(routing: true) do |record, membership|
          ConversationRouting.update!(record, actor: membership.user, changes: json_parameters)
        end
        render json: { conversation: conversation_json(conversation) }
      end

      private

      def conversations
        membership = membership_scope.first!
        Conversation.where(workspace_id: membership.workspace_id)
      end

      def membership_scope
        session = AgentSession.authenticate(bearer_token) || raise(Unauthorized)
        Membership.where(user_id: session.user_id, workspace_id: path_id!(:workspace_id))
      end

      def with_conversation_for_update(routing: false, &block)
        scope = membership_scope
        if routing
          ConversationRouting.synchronize(scope.first!.workspace_id) { lock_conversation(scope, &block) }
        else
          ApplicationRecord.transaction { lock_conversation(scope, &block) }
        end
      end

      def lock_conversation(scope)
        membership = scope.lock("FOR KEY SHARE").first!
        conversation = Conversation.lock.find_by!(workspace_id: membership.workspace_id, id: path_id!(:conversation_id))
        yield conversation, membership
      end

      def conversation_json(conversation)
        {
          id: conversation.id,
          inbox_id: conversation.inbox_id,
          status: conversation.status,
          assignee_id: conversation.assignee_id,
          team_id: conversation.team_id,
          snoozed_until: conversation.snoozed_until&.iso8601(6),
          routing_timezone: conversation.inbox.business_hours_timezone || "UTC",
          customer_name: conversation.contact&.name,
          created_at: conversation.created_at.iso8601(6),
          updated_at: conversation.updated_at.iso8601(6)
        }
      end

      def inbox_conversation_json(conversation)
        conversation_json(conversation).merge(
          last_customer_message_at: conversation.last_customer_message_at&.iso8601(6),
          last_read_message_id: conversation.last_read_message_id,
          unread_count: conversation.unread_count,
          last_message_preview: conversation.last_message_preview,
          tags: conversation.conversation_tags.map(&:as_tag_json)
        )
      end

      def inbox_result_json(result)
        {
          conversations: result.conversations.map do |conversation|
            row = inbox_conversation_json(conversation)
            match = result.search_matches[conversation.id]
            match ? row.merge(search_match: match) : row
          end,
          next_cursor: result.next_cursor,
          unread_conversation_count: result.unread_conversation_count
        }
      end

      def timeline_entry_json(record)
        return record.timeline_json unless record.is_a?(Message)

        {
          id: record.id, kind: "message", created_at: record.created_at.iso8601(6),
          author: ConversationTimelineEntry.person(record.sender_user),
          message: message_json(record).merge(position: record.position)
        }
      end

      def render_conflict(error)
        render_error(:conflict, "client_message_id_conflict", error.message)
      end

      def render_note_conflict(error)
        render_error(:conflict, "client_request_id_conflict", error.message)
      end
    end
  end
end
