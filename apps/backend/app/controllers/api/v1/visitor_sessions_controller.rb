module Api
  module V1
    class VisitorSessionsController < BaseController
      def create
        inbox = Inbox.find(path_id!(:inbox_id))
        session, token = VisitorSession.issue!(inbox: inbox)

        render json: { token: token, expires_at: session.expires_at.iso8601(6) }, status: :created
      end
    end
  end
end
