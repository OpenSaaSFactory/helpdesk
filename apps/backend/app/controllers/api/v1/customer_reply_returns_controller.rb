module Api
  module V1
    class CustomerReplyReturnsController < BaseController
      before_action :hide_referrer

      rescue_from PersistConversationMessage::InvalidInput, with: :render_invalid_request
      rescue_from PersistConversationMessage::Conflict, with: :render_conflict

      def preview
        access = return_access!(json_field("reference"))
        render json: {
          method: access.conversation.contact.member? ? "member" : "anonymous",
          support_url: access.support_url
        }
      end

      def open
        session = VisitorSession.authenticate(bearer_token) || raise(Unauthorized)
        access = return_access!(json_field("reference"))
        result = access.with_current do |conversation, preference|
          raise ActiveRecord::RecordNotFound unless preference.configured_inbox? && session.reload.active?

          if session.member?
            MemberConversation.find!(session, conversation.id)
          elsif conversation.visitor_session_id == session.id &&
                conversation.workspace_id == session.workspace_id && conversation.inbox_id == session.inbox_id
            conversation
          else
            raise ActiveRecord::RecordNotFound
          end
        end
        render json: { conversation: conversation_json(result) }
      end

      def challenge
        values = json_parameters
        return head(:accepted) unless CustomerReplyMailer.configuration

        access = return_access!(values["reference"])
        email = CustomerReplyPreference.normalize_email(values["email"])
        access.with_current do |conversation, preference|
          next unless guest_return?(conversation, preference, email)

          CustomerEmailRateLimit.consume!(inbox_id: conversation.inbox_id, email: email, subject: access.id, ip: request.remote_ip)
          CustomerEmailChallenge.issue!(preference:, email:, purpose: "return", subject: access.id)
        end
        head :accepted
      rescue ActiveRecord::RecordNotFound, CustomerReplyPreference::InvalidEmail, CustomerEmailRateLimit::Limited
        head :accepted
      end

      def session
        values = json_parameters
        access = return_access!(values["reference"])
        email = CustomerReplyPreference.normalize_email(values["email"])
        result = access.with_current do |conversation, preference|
          next unless guest_return?(conversation, preference, email)

          CustomerEmailChallenge.verify(preference:, email:, purpose: "return", subject: access.id, code: values["code"]) do
            issued_session, bearer = CustomerReplySession.issue!(access:)
            {
              token: bearer, expires_at: issued_session.expires_at.iso8601(6),
              conversation: conversation_json(conversation)
            }
          end
        end
        raise Unauthorized unless result

        render json: result, status: :created
      rescue ActiveRecord::RecordNotFound, CustomerReplyPreference::InvalidEmail
        raise Unauthorized
      end

      def messages
        session = return_session!
        result = session.with_active do |conversation|
          records, next_cursor = page(conversation.messages.includes(:attachments), by: :position)
          {
            messages: records.map { |message| message_json(message).merge(position: message.position) },
            next_cursor: next_cursor, conversation: conversation_json(conversation)
          }
        end
        render json: result
      end

      def reply
        session = return_session!
        values = json_parameters
        result = ConversationRouting.synchronize(session.conversation.workspace_id) do
          session.with_active do |conversation|
            PersistConversationMessage.call(
              conversation:, client_message_id: values["client_message_id"], body: values["body"],
              attachment_ids: values.fetch("attachment_ids", []),
              attachment_access: ConversationAttachmentAccess.for_conversation(session, conversation, "return")
            )
          end
        end
        render json: { message: message_json(result.message).merge(position: result.message.position) },
          status: result.created ? :created : :ok
      end

      def unsubscribe
        access = CustomerReplyAccess.find_reference!(json_field("reference"), purpose: "unsubscribe")
        access.with_current { |_conversation, preference| preference.revoke! }
        head :no_content
      end

      private

      def return_access!(reference)
        access = CustomerReplyAccess.find_reference!(reference, purpose: "reply")
        raise ActiveRecord::RecordNotFound unless access.customer_reply_preference.configured_inbox?

        access
      end

      def guest_return?(conversation, preference, email)
        preference.configured_inbox? && !conversation.contact.member? &&
          CustomerReplyPreference.email_digest(email) == preference.email_digest
      end

      def return_session!
        CustomerReplySession.authenticate(bearer_token) || raise(Unauthorized)
      end

      def conversation_json(conversation)
        { id: conversation.id, status: conversation.status }
      end

      def hide_referrer
        response.headers["Referrer-Policy"] = "no-referrer"
      end

      def render_conflict
        render_error(:conflict, "client_message_id_conflict", "This client_message_id was already used for different text or attachments.")
      end
    end
  end
end
