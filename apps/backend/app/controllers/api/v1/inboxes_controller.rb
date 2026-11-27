module Api
  module V1
    class InboxesController < BaseController
      before_action :require_workspace_admin

      def index
        inboxes = Inbox.where(workspace_id: @membership.workspace_id).order(:name, :id)
        render json: { inboxes: inboxes.map { |inbox| inbox_json(inbox) } }
      end

      def create
        name = json_field("name")
        unless name.is_a?(String) && name.valid_encoding? && !name.include?("\0") && name.strip.present? && name.strip.length <= 120
          raise InvalidRequest, "Enter an inbox name of up to 120 characters."
        end

        inbox = Inbox.create!(workspace_id: @membership.workspace_id, name: name.strip)
        render json: { inbox: inbox_json(inbox) }, status: :created
      end

      private

      def require_workspace_admin
        session = AgentSession.authenticate(bearer_token)
        raise Unauthorized unless session

        @membership = Membership.find_by!(workspace_id: path_id!(:workspace_id), user_id: session.user_id, role: :admin)
      end

      def inbox_json(inbox)
        { id: inbox.id, name: inbox.name }
      end
    end
  end
end
