module Api
  module V1
    class CustomerReplyPresenceController < BaseController
      def update
        values = json_parameters
        tab_id, sequence, active, message_id = values.values_at("tab_id", "sequence", "active", "message_id")
        unless tab_id.is_a?(String) && UUID.match?(tab_id) && sequence.is_a?(Integer) &&
            sequence.between?(1, CustomerReplyPresence::MAX_SEQUENCE) && [true, false].include?(active) &&
            (message_id.nil? || (active && message_id.is_a?(String) && UUID.match?(message_id)))
          raise InvalidRequest, "Provide a tab UUID, positive sequence and boolean active state, with an optional visible reply UUID."
        end

        with_conversation(path_id!(:conversation_id)) do |conversation, session|
          next unless CustomerReplyMailer.configuration &&
            CustomerReplyPreference.configured_inbox?(conversation.inbox, contact: conversation.contact)

          CustomerReplyPresence.record!(conversation: conversation, session: session, tab_id: tab_id,
            sequence: sequence, active: active, message_id: message_id)
        end
        head :no_content
      end

      def delivery_status
        agent = AgentSession.authenticate(bearer_token) || raise(Unauthorized)
        membership = Membership.find_by!(user_id: agent.user_id, workspace_id: path_id!(:workspace_id))
        conversation = Conversation.find_by!(workspace_id: membership.workspace_id, id: path_id!(:conversation_id))
        preference = CustomerReplyPreference.find_by(conversation_id: conversation.id)
        if preference&.enabled?
          delivery = CustomerReplyDelivery.for_generation(preference).order(first_reply_position: :desc).first
          render json: { status: delivery&.public_status, masked_email: preference.masked_email }
        else
          render json: { status: nil, masked_email: nil }
        end
      end

      private

      def with_conversation(id)
        if (session = VisitorSession.authenticate(bearer_token))
          session.with_lock do
            raise Unauthorized unless session.active?

            conversation = CustomerReplyConversation.find!(session, id)
            conversation.with_lock do
              yield conversation, session
            end
          end
        elsif (session = CustomerReplySession.authenticate(bearer_token))
          session.with_active do |conversation|
            raise ActiveRecord::RecordNotFound unless conversation.id == id.downcase

            yield conversation, session
          end
        else
          raise Unauthorized
        end
      end
    end
  end
end
