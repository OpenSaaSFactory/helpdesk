module Api
  module V1
    class SetupController < BaseController
      rescue_from FirstRunSetup::Disabled, with: :render_not_found
      rescue_from FirstRunSetup::InvalidToken, with: :render_unauthorized
      rescue_from FirstRunSetup::AlreadyCompleted, with: :render_already_completed
      rescue_from FirstRunSetup::InvalidInput, with: :render_invalid_request
      rescue_from ActiveRecord::RecordInvalid, with: :render_invalid_record

      def show
        render json: { available: FirstRunSetup.available? }
      end

      def create
        input = json_parameters
        result = FirstRunSetup.create!(setup_token: input["setup_token"], workspace_name: input["workspace_name"],
          email: input["email"], password: input["password"])
        render json: {
          token: result.fetch(:token), expires_at: result.fetch(:session).expires_at.iso8601(6),
          workspace_id: result.fetch(:workspace_id), inbox_id: result.fetch(:inbox_id)
        }, status: :created
      end

      private

      def render_already_completed
        render_error(:conflict, "setup_already_completed", "Initial setup is already complete.")
      end

      def render_invalid_record(error)
        render_error(:unprocessable_content, "invalid_request", error.record.errors.full_messages.to_sentence)
      end
    end
  end
end
