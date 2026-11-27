module Api
  module V1
    class InvitationsController < BaseController
      rescue_from AcceptWorkspaceInvitation::Forbidden, with: :render_invitation_forbidden
      rescue_from AcceptWorkspaceInvitation::InvalidPassword, with: :render_invalid_invitation_password

      def preview
        invitation = WorkspaceInvitation.find_pending!(json_field("invitation_token"))
        render json: {
          workspace_name: invitation.workspace.name,
          email: invitation.email,
          role: invitation.role,
          requires_sign_in: User.exists?(email: invitation.email)
        }
      end

      def accept
        data = json_parameters
        invitation = WorkspaceInvitation.find_pending!(data["invitation_token"])
        accepted = AcceptWorkspaceInvitation.call(
          invitation: invitation,
          authenticated_user: AgentSession.authenticate(bearer_token)&.user,
          authorization_present: request.authorization.present?,
          password: data["password"]
        )
        render json: {
          token: accepted.token,
          expires_at: accepted.session.expires_at.iso8601(6),
          workspace_id: accepted.workspace_id
        }
      end

      private

      def render_invitation_forbidden
        render_error(:forbidden, "forbidden", "Sign in with the invited email address.")
      end

      def render_invalid_invitation_password
        render_invalid_request(InvalidRequest.new("Password must be at least 12 characters and no more than 72 bytes."))
      end
    end
  end
end
