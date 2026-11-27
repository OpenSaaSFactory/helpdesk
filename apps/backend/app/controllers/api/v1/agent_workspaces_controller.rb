module Api
  module V1
    class AgentWorkspacesController < BaseController
      def index
        user = authenticated_user
        memberships = user.memberships.includes(:workspace).map do |membership|
          { id: membership.workspace_id, name: membership.workspace.name, role: membership.role }
        end
        render json: { workspaces: memberships.sort_by { |workspace| [workspace[:name], workspace[:id]] } }
      end

      def members
        user = authenticated_user
        workspace_id = path_id!(:workspace_id)
        user.memberships.find_by!(workspace_id: workspace_id)
        memberships = Membership.where(workspace_id: workspace_id).includes(:user).map do |membership|
          { id: membership.user_id, email: membership.user.email, role: membership.role }
        end
        render json: { members: memberships.sort_by { |member| member[:email] } }
      end

      private

      def authenticated_user
        session = AgentSession.authenticate(bearer_token) || raise(Unauthorized)
        session.user
      end
    end
  end
end
