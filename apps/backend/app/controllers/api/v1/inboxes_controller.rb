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

      def identity_source
        inbox = Inbox.find_by!(workspace_id: @membership.workspace_id, id: path_id!(:inbox_id))
        values = json_parameters
        raise InvalidRequest, "Provide an identity_source_id or null." unless values.key?("identity_source_id")

        source_id = values["identity_source_id"]
        unless source_id.nil? || (source_id.is_a?(String) && UUID.match?(source_id))
          raise InvalidRequest, "identity_source_id must be a UUID or null."
        end

        inbox.with_lock do
          source = IdentitySource.find_by!(workspace_id: @membership.workspace_id, id: source_id) if source_id
          if inbox.identity_source_id != source&.id
            inbox.update!(identity_source: source)
            VisitorSession.where(workspace_id: inbox.workspace_id, inbox_id: inbox.id, revoked_at: nil)
              .where(contact_id: Contact.where.not(identity_source_id: nil).select(:id)).update_all(revoked_at: Time.current)
          end
        end
        render json: { inbox: inbox_json(inbox) }
      end

      private

      def require_workspace_admin
        session = AgentSession.authenticate(bearer_token)
        raise Unauthorized unless session

        @membership = Membership.find_by!(workspace_id: path_id!(:workspace_id), user_id: session.user_id, role: :admin)
      end

      def inbox_json(inbox)
        { id: inbox.id, name: inbox.name, identity_source_id: inbox.identity_source_id }
      end
    end
  end
end
