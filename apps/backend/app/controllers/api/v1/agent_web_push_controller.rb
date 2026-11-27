module Api
  module V1
    class AgentWebPushController < BaseController
      rescue_from AgentPushSubscription::SignedOut, with: :render_unauthorized

      before_action :authenticate_session

      def show
        render json: { public_key: AgentWebPush.configuration&.fetch(:public_key) }
      end

      def create
        raise InvalidRequest, "Browser push is not configured." unless AgentWebPush.configuration

        subscription, created = AgentPushSubscription.enroll!(@agent_session, subscription_attributes)
        render json: { id: subscription.id }, status: created ? :created : :ok
      rescue AgentPushSubscription::EnrollmentConflict
        raise InvalidRequest, "This browser subscription is already registered to another account."
      end

      def destroy
        AgentPushSubscription.transaction do
          subscription = AgentPushSubscription
            .where(agent_session_id: AgentSession.where(user_id: @agent_session.user_id).select(:id))
            .lock.find(path_id!(:subscription_id))
          subscription.revoke!
        end
        head :no_content
      end

      private

      def authenticate_session
        @agent_session = AgentSession.authenticate(bearer_token) || raise(Unauthorized)
      end

      def subscription_attributes
        values = json_parameters
        endpoint = AgentWebPush.endpoint_uri(values["endpoint"])
        raise InvalidRequest, "A supported HTTPS push endpoint is required." unless endpoint

        keys = values["keys"]
        p256dh = keys["p256dh"] if keys.is_a?(Hash)
        auth = keys["auth"] if keys.is_a?(Hash)
        unless AgentWebPush.valid_browser_keys?(p256dh, auth)
          raise InvalidRequest, "Valid Web Push encryption keys are required."
        end

        {
          endpoint: endpoint.to_s, p256dh: p256dh, push_auth: auth,
          expires_at: subscription_expiry(values["expirationTime"])
        }
      end

      def subscription_expiry(value)
        return if value.nil?
        unless value.is_a?(Numeric) && value.finite? && value.between?(1, 253_402_300_799_999)
          raise InvalidRequest, "expirationTime must be a future Unix time in milliseconds or null."
        end

        expires_at = Time.at(value.to_r / 1000)
        raise InvalidRequest, "This browser subscription has expired." unless expires_at > Time.current

        expires_at
      end
    end
  end
end
