module Api
  module V1
    class AgentSessionsController < BaseController
      def create
        email = json_field("email")
        password = json_field("password")
        unless email.is_a?(String) && email.bytesize <= 254 && !email.include?("\0") &&
            password.is_a?(String) && password.bytesize.between?(1, 72) && !password.include?("\0")
          raise InvalidRequest, "A valid email and password are required."
        end

        user = User.authenticate_by(email: email, password: password)
        raise Unauthorized unless user

        session, token = AgentSession.issue!(user: user)
        render json: { token: token, expires_at: session.expires_at.iso8601(6) }, status: :created
      end

      def destroy
        session = AgentSession.for_sign_out(bearer_token) || raise(Unauthorized)
        session.sign_out!
        head :no_content
      end
    end
  end
end
