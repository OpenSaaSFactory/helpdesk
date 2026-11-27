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
          if source && inbox.customer_reply_notifications_enabled? && !CustomerReplySupportUrl.parse(inbox.customer_reply_return_url)
            raise InvalidRequest, "Set a customer support page URL before linking member identity."
          end
          if inbox.identity_source_id != source&.id
            inbox.update!(identity_source: source)
            VisitorSession.where(workspace_id: inbox.workspace_id, inbox_id: inbox.id, revoked_at: nil)
              .where(contact_id: Contact.where.not(identity_source_id: nil).select(:id)).update_all(revoked_at: Time.current)
          end
        end
        render json: { inbox: inbox_json(inbox) }
      end

      def customer_reply_notifications
        inbox = Inbox.find_by!(workspace_id: @membership.workspace_id, id: path_id!(:inbox_id))
        values = json_parameters
        enabled = values["enabled"]
        unless enabled == true || enabled == false
          raise InvalidRequest, "enabled must be true or false."
        end

        inbox.with_lock do
          url = values.fetch("return_url", inbox.customer_reply_return_url)
          uri = CustomerReplySupportUrl.parse(url) unless url.nil?
          if !url.nil? && !uri
            raise InvalidRequest, "Provide a valid customer support page URL or null."
          end
          if enabled
            raise InvalidRequest, "Configure SMTP and the public Helpdesk origin first." unless CustomerReplyMailer.configuration
            raise InvalidRequest, "Set a customer support page URL for the member inbox." if inbox.identity_source_id && !uri
          end
          inbox.update!(customer_reply_notifications_enabled: enabled, customer_reply_return_url: uri&.to_s)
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
        data = {
          id: inbox.id, name: inbox.name, identity_source_id: inbox.identity_source_id,
          customer_reply_notifications: {
            configured: !!CustomerReplyMailer.configuration,
            enabled: inbox.customer_reply_notifications_enabled?,
            return_url: inbox.customer_reply_return_url
          }
        }
        if inbox.business_hours_timezone || inbox.business_hours_enabled? || inbox.business_hours_schedule.any? || inbox.default_team_id
          data[:routing] = inbox.routing_json
        end
        data
      end
    end
  end
end
