module Api
  module V1
    class AgentConversationsController < BaseController
      rescue_from PersistConversationMessage::InvalidInput, with: :render_invalid_request
      rescue_from PersistConversationMessage::Conflict, with: :render_conflict
      rescue_from AgentInboxQuery::InvalidFilters, with: :render_invalid_request

      def index
        query = request.query_parameters
        if query.keys.intersect?(%w[view status unread cursor])
          result = AgentInboxQuery.new(membership_scope.first!).page(query, limit: page_size)
          return render json: {
            conversations: result.conversations.map { |conversation| inbox_conversation_json(conversation) },
            next_cursor: result.next_cursor,
            unread_conversation_count: result.unread_conversation_count
          }
        end

        records, next_cursor = page(conversations.includes(:contact))
        render json: { conversations: records.map { |conversation| conversation_json(conversation) }, next_cursor: next_cursor }
      end

      def show
        conversation = AgentInboxQuery.new(membership_scope.first!).find(path_id!(:conversation_id))
        render json: { conversation: inbox_conversation_json(conversation) }
      end

      def messages
        conversation = conversations.find(path_id!(:conversation_id))
        order = request.query_parameters["order"]
        raise InvalidRequest, "order must be position." if order && order != "position"

        records, next_cursor = page(conversation.messages, by: order == "position" ? :position : :created_at)
        render json: {
          messages: records.map { |message| order == "position" ? message_json(message).merge(position: message.position) : message_json(message) },
          next_cursor: next_cursor
        }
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
        result = with_conversation_for_update do |conversation, membership|
          values = json_parameters
          PersistConversationMessage.call(
            conversation: conversation, agent: membership.user,
            client_message_id: values["client_message_id"], body: values["body"]
          )
        end
        render json: { message: message_json(result.message) }, status: result.created ? :created : :ok
      end

      def update
        conversation = with_conversation_for_update do |record, membership|
          record.update!(workflow_changes(membership.workspace_id))
          notification_kind = "conversation_assigned" if record.saved_change_to_assignee_id? &&
            record.assignee_id && record.assignee_id != membership.user_id
          if record.saved_changes?
            OutboxEvent.record!(conversation: record, type: "conversation.changed", notification_kind: notification_kind)
          end
          record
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

      def with_conversation_for_update
        ApplicationRecord.transaction do
          membership = membership_scope.lock("FOR KEY SHARE").first!
          conversation = Conversation.lock.find_by!(workspace_id: membership.workspace_id, id: path_id!(:conversation_id))
          yield conversation, membership
        end
      end

      def workflow_changes(workspace_id)
        values = json_parameters.slice("status", "assignee_id")
        raise InvalidRequest, "Provide status or assignee_id." if values.empty?

        if values.key?("status") && !Conversation.statuses.key?(values["status"])
          raise InvalidRequest, "status must be open or resolved."
        end

        id = values["assignee_id"]
        if id
          unless id.is_a?(String) && UUID.match?(id) &&
              Membership.where(workspace_id: workspace_id, user_id: id).lock("FOR KEY SHARE").take
            raise InvalidRequest, "assignee_id must identify a member of this workspace."
          end
        elsif id == false
          raise InvalidRequest, "assignee_id must identify a member of this workspace."
        end
        values
      end

      def conversation_json(conversation)
        {
          id: conversation.id,
          inbox_id: conversation.inbox_id,
          status: conversation.status,
          assignee_id: conversation.assignee_id,
          customer_name: conversation.contact&.name,
          created_at: conversation.created_at.iso8601(6),
          updated_at: conversation.updated_at.iso8601(6)
        }
      end

      def inbox_conversation_json(conversation)
        conversation_json(conversation).merge(
          last_customer_message_at: conversation.last_customer_message_at&.iso8601(6),
          last_read_message_id: conversation.last_read_message_id,
          unread_count: conversation.unread_count
        )
      end

      def render_conflict(error)
        render_error(:conflict, "client_message_id_conflict", error.message)
      end
    end
  end
end
