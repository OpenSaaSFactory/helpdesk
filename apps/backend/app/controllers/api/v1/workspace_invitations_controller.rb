module Api
  module V1
    class WorkspaceInvitationsController < BaseController
      rescue_from WorkspaceInvitation::AlreadyPending, with: :render_already_pending
      rescue_from WorkspaceInvitation::AlreadyMember, with: :render_already_member

      def index
        records = invitations(admin_membership.first!).order(created_at: :desc, id: :desc)
        render json: { invitations: records.map { |invitation| invitation_json(invitation) } }
      end

      def create
        invitation, token = Membership.transaction do
          membership = admin_membership.lock("FOR SHARE").first!
          email, role = invitation_input
          WorkspaceInvitation.issue!(workspace: membership.workspace, email: email, role: role)
        end
        render json: { invitation: invitation_json(invitation), invitation_token: token }, status: :created
      end

      def destroy
        Membership.transaction do
          membership = admin_membership.lock("FOR SHARE").first!
          invitations(membership).find(path_id!(:id)).revoke!
        end
        head :no_content
      end

      private

      def admin_membership
        session = AgentSession.authenticate(bearer_token) || raise(Unauthorized)
        Membership.where(workspace_id: path_id!(:workspace_id), user_id: session.user_id, role: "admin")
      end

      def invitations(membership)
        WorkspaceInvitation.where(workspace_id: membership.workspace_id)
      end

      def invitation_input
        data = json_parameters
        email = data["email"]
        role = data.fetch("role", "agent")
        unless email.is_a?(String) && email.valid_encoding? && !email.include?("\0")
          raise InvalidRequest, "Provide a valid email address."
        end

        email = User.normalize_value_for(:email, email)
        unless email.bytesize <= 254 && URI::MailTo::EMAIL_REGEXP.match?(email)
          raise InvalidRequest, "Provide a valid email address."
        end
        unless Membership.roles.key?(role)
          raise InvalidRequest, "role must be admin or agent."
        end

        [email, role]
      end

      def invitation_json(invitation)
        {
          id: invitation.id, email: invitation.email, role: invitation.role,
          status: invitation.status, expires_at: invitation.expires_at.iso8601(6)
        }
      end

      def render_already_pending
        render_error(:conflict, "invitation_already_pending", "This email already has a pending invitation.")
      end

      def render_already_member
        render_error(:conflict, "already_workspace_member", "This email already belongs to the workspace.")
      end
    end
  end
end
