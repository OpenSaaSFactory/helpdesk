module Api
  module V1
    class VisitorMessagesController < BaseController
      rescue_from CreateVisitorMessage::InvalidInput, with: :render_invalid_request
      rescue_from CreateVisitorMessage::ExpiredSession, with: :render_unauthorized
      rescue_from CreateVisitorMessage::Conflict, with: :render_conflict

      def index
        session = visitor_session!
        messages = Message.where(
          workspace_id: session.workspace_id,
          conversation_id: Conversation.where(workspace_id: session.workspace_id, visitor_session_id: session.id).select(:id)
        )
        records, next_cursor = page(messages)
        render json: { messages: records.map { |message| message_json(message) }, next_cursor: next_cursor }
      end

      def create
        result = CreateVisitorMessage.call(
          visitor_session: visitor_session!,
          client_message_id: json_field("client_message_id"),
          body: json_field("body")
        )
        render json: { message: message_json(result.message) }, status: result.created ? :created : :ok
      end

      private

      def visitor_session!
        VisitorSession.authenticate(bearer_token) || raise(Unauthorized)
      end

      def render_conflict
        render_error(:conflict, "client_message_id_conflict", "This client_message_id was already used for another message body.")
      end
    end
  end
end
