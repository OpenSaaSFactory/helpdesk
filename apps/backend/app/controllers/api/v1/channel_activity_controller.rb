module Api
  module V1
    class ChannelActivityController < BaseController
      def create_action
        membership = enabled_admin!
        request_id, attributes = action_input
        action = ChannelAction.create_or_find_by!(workspace_id: membership.workspace_id, request_id: request_id) do |pending|
          pending.assign_attributes(attributes.merge(initiator: membership.user))
        end
        created = action.previously_new_record?
        if action.attributes.slice(*attributes.keys) != attributes
          return render_error(:conflict, "request_id_conflict", "The request ID already identifies a different action.")
        end
        action.update!(ChannelConnector.dispatch(action)) if created
        render json: { action: action_json(action) }, status: created ? :created : :ok
      end

      def actions
        records, next_cursor = page(ChannelAction.where(workspace_id: enabled_admin!.workspace_id))
        render json: { actions: records.map { |action| action_json(action) }, next_cursor: next_cursor }
      end

      def events
        records, next_cursor = page(ChannelEvent.where(workspace_id: enabled_admin!.workspace_id))
        render json: { events: records.map { |event| event.payload.merge("id" => event.id) }, next_cursor: next_cursor }
      end

      def ingest
        workspace_id = ChannelConnector.workspace_id
        raise ActiveRecord::RecordNotFound unless workspace_id
        expected = ChannelConnector.token
        unless bearer_token && expected && ActiveSupport::SecurityUtils.secure_compare(bearer_token, expected)
          raise Unauthorized
        end

        payload, occurred_at = event_input
        workspace = Workspace.find(workspace_id)
        ChannelEvent.create_or_find_by!(workspace: workspace, event_id: payload.fetch("event_id")) do |event|
          event.assign_attributes(payload: payload, occurred_at: occurred_at)
        end
        head :no_content
      end

      private

      def enabled_admin!
        session = AgentSession.authenticate(bearer_token) || raise(Unauthorized)
        workspace_id = path_id!(:workspace_id)
        raise ActiveRecord::RecordNotFound unless workspace_id == ChannelConnector.workspace_id

        Membership.find_by!(workspace_id: workspace_id, user_id: session.user_id, role: "admin")
      end

      def action_input
        values = json_parameters
        request_id, kind, to, body = values.values_at("request_id", "kind", "to", "body")
        unless request_id.is_a?(String) && UUID.match?(request_id) && %w[sms call].include?(kind) &&
            to.is_a?(String) && /\A\+?[0-9]{7,15}\z/.match?(to)
          raise InvalidRequest, "Provide a UUID request_id, sms or call kind, and a valid to number."
        end
        if kind == "sms"
          unless body.is_a?(String) && body.present? && body.length <= 2000 && !body.include?("\0")
            raise InvalidRequest, "An SMS body must have 1 to 2000 characters."
          end
        elsif !body.nil?
          raise InvalidRequest, "A call action cannot have a body."
        end
        [request_id, { "kind" => kind, "destination" => to, "body" => body }]
      end

      def event_input
        required = %w[event_id kind provider_id status direction from to occurred_at]
        payload = json_parameters.slice(*required, "body")
        unless required.all? { |key| bounded_string?(payload[key], 100) } &&
            (!payload.key?("body") || bounded_string?(payload["body"], 4000, allow_empty: true)) &&
            %w[sms call].include?(payload["kind"]) && %w[inbound outbound].include?(payload["direction"])
          raise InvalidRequest, "Invalid channel event."
        end
        [payload, Time.iso8601(payload.fetch("occurred_at"))]
      rescue ArgumentError
        raise InvalidRequest, "occurred_at must be an ISO 8601 timestamp."
      end

      def bounded_string?(value, limit, allow_empty: false)
        value.is_a?(String) && (allow_empty || !value.empty?) && value.length <= limit && !value.include?("\0")
      end

      def action_json(action)
        {
          id: action.id, request_id: action.request_id, kind: action.kind, to: action.destination,
          status: action.delivery_status, provider_id: action.provider_id, created_at: action.created_at.iso8601(6)
        }
      end
    end
  end
end
