module Api
  module V1
    class MemberSessionsController < BaseController
      rescue_from MemberIdentityProof::Invalid, with: :render_unauthorized
      rescue_from CreateVisitorMessage::ExpiredSession, with: :render_unauthorized

      def create
        token = json_field("identity_token")
        inbox = Inbox.find(path_id!(:inbox_id))
        session, bearer = inbox.with_lock("FOR SHARE") do
          source = IdentitySource.lock("FOR SHARE").find_by(id: inbox.identity_source_id, workspace_id: inbox.workspace_id)
          raise Unauthorized unless source

          member_id, profile = MemberIdentityProof.verify!(token, source: source, inbox: inbox)
          contact = Contact.create_or_find_by!(workspace_id: inbox.workspace_id, identity_source_id: source.id, external_member_id: member_id)
          contact.with_lock do
            contact.update!(profile) unless profile.empty?
            VisitorSession.issue_member!(inbox: inbox, contact: contact)
          end
        end
        conversation = MemberConversation.current(session)
        render json: {
          token: bearer, expires_at: session.expires_at.iso8601(6), contact_id: session.contact_id,
          conversation: conversation && { id: conversation.id, status: conversation.status }
        }, status: :created
      end

      def destroy
        session = VisitorSession.authenticate(bearer_token)
        raise Unauthorized unless session&.member?

        session.revoke!
        head :no_content
      end
    end
  end
end
