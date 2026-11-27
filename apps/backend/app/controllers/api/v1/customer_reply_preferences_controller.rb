module Api
  module V1
    class CustomerReplyPreferencesController < BaseController
      rescue_from CustomerReplyPreference::InvalidEmail, with: :render_invalid_request
      rescue_from CustomerEmailRateLimit::Limited, with: :render_rate_limited

      def show
        state = with_conversation do |_session, conversation|
          preference_state(conversation, CustomerReplyPreference.find_by(conversation: conversation))
        end
        render json: state
      end

      def challenge
        record = with_conversation do |session, conversation|
          require_available!(conversation)
          email = CustomerReplyPreference.normalize_email(json_field("email"))
          CustomerEmailRateLimit.consume!(inbox_id: conversation.inbox_id, email: email, subject: session.id, ip: request.remote_ip)
          preference = CustomerReplyPreference.for_conversation!(conversation)
          if preference.enabled? && preference.email_digest != CustomerReplyPreference.email_digest(email)
            preference.revoke!
          end
          CustomerEmailChallenge.issue!(preference: preference, email: email, purpose: "consent", subject: session.id)
        end
        render json: { challenge_id: record.id }, status: :accepted
      end

      def verify
        state = with_conversation do |session, conversation|
          require_available!(conversation)
          values = json_parameters
          id = values["challenge_id"]
          preference = CustomerReplyPreference.find_by(conversation: conversation)
          next unless preference && id.is_a?(String) && UUID.match?(id)

          CustomerEmailChallenge.verify(
            preference: preference, purpose: "consent", subject: session.id, challenge_id: id, code: values["code"]
          ) do |challenge|
            preference.enable!(challenge.email)
            preference_state(conversation, preference)
          end
        end
        raise InvalidRequest, "The verification code is invalid or expired." unless state

        render json: state
      end

      def destroy
        with_conversation do |_session, conversation|
          CustomerReplyPreference.find_by(conversation: conversation)&.revoke!
        end
        head :no_content
      end

      private

      def with_conversation
        session = VisitorSession.authenticate(bearer_token) || raise(Unauthorized)
        session.with_lock("FOR SHARE") do
          raise Unauthorized unless session.active?

          conversation = CustomerReplyConversation.find!(session, path_id!(:conversation_id))
          conversation.with_lock { yield session, conversation }
        end
      end

      def available?(conversation)
        conversation.last_customer_message_position.positive? &&
          CustomerReplyPreference.configured_inbox?(conversation.inbox, contact: conversation.contact) &&
          !!CustomerReplyMailer.configuration
      end

      def require_available!(conversation)
        raise InvalidRequest, "Customer reply notifications are not available." unless available?(conversation)
      end

      def preference_state(conversation, preference)
        {
          available: available?(conversation), enabled: preference&.enabled? || false,
          masked_email: preference&.masked_email
        }
      end

      def render_rate_limited
        render_error(:too_many_requests, "verification_rate_limited", "Try again later.")
      end
    end
  end
end
