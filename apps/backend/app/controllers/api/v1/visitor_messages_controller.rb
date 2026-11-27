module Api
  module V1
    class VisitorMessagesController < BaseController
      rescue_from CreateVisitorMessage::InvalidInput, with: :render_invalid_request
      rescue_from CreateVisitorMessage::ExpiredSession, with: :render_unauthorized
      rescue_from CreateVisitorMessage::Conflict, with: :render_conflict
      rescue_from MemberConversation::OpenConversation, with: :render_open_conversation

      def index
        session = visitor_session!
        conversation = selected_conversation(session)
        messages = conversation ? conversation.messages : Message.none
        records, next_cursor = page(messages.includes(:attachments))
        collection = { messages: records.map { |message| message_json(message) }, next_cursor: next_cursor }
        collection[:conversation] = thread_json(conversation) if session.member?
        render json: with_operating_hours(collection, session.inbox)
      end

      def create
        session = visitor_session!
        values = json_parameters
        raise ActiveRecord::RecordNotFound unless session.member? || values["conversation_id"].nil?

        result = CreateVisitorMessage.call(
          visitor_session: session,
          client_message_id: values["client_message_id"],
          body: values["body"],
          conversation_id: values["conversation_id"], attachment_ids: values.fetch("attachment_ids", [])
        )
        envelope = with_operating_hours({ message: message_json(result.message) }, session.inbox)
        render json: envelope, status: result.created ? :created : :ok
      end

      def start_conversation
        session = visitor_session!
        raise Unauthorized unless session.member?

        conversation = MemberConversation.start!(visitor_session: session, previous_conversation_id: json_field("previous_conversation_id"))
        render json: { conversation: thread_json(conversation) }
      end

      private

      def with_operating_hours(envelope, inbox)
        hours = BusinessHours.new(inbox).status_at(Time.current)
        envelope[:operating_hours] = hours if hours
        envelope
      end

      def selected_conversation(session)
        query = request.query_parameters
        if query.key?("conversation_id")
          raise ActiveRecord::RecordNotFound unless session.member?

          return MemberConversation.find!(session, query["conversation_id"])
        end
        session.member? ? MemberConversation.current(session) : session.conversation
      end

      def thread_json(conversation)
        { id: conversation.id, status: conversation.status } if conversation
      end

      def visitor_session!
        VisitorSession.authenticate(bearer_token) || raise(Unauthorized)
      end

      def render_conflict
        render_error(:conflict, "client_message_id_conflict", "This client_message_id was already used for different text or attachments.")
      end

      def render_open_conversation
        render_error(:conflict, "conversation_open", "Resolve the previous conversation before starting a new one.")
      end
    end
  end
end
