module Api
  module V1
    class BaseController < ApplicationController
      Unauthorized = Class.new(StandardError)
      InvalidRequest = Class.new(StandardError)

      UUID = /\A[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\z/i
      DEFAULT_PAGE_SIZE = 50
      MAX_PAGE_SIZE = 100

      before_action :disable_caching

      rescue_from Unauthorized, with: :render_unauthorized
      rescue_from InvalidRequest, with: :render_invalid_request
      rescue_from ActiveRecord::RecordNotFound, with: :render_not_found
      rescue_from ActionDispatch::Http::Parameters::ParseError, with: :render_invalid_json

      private

      def disable_caching
        response.headers["Cache-Control"] = "no-store"
      end

      def bearer_token
        request.authorization.to_s[/\ABearer ([^\s,]+)\z/i, 1]
      end

      def path_id!(key)
        id = request.path_parameters[key]
        raise ActiveRecord::RecordNotFound unless UUID.match?(id.to_s)

        id
      end

      def json_field(key)
        json_parameters[key]
      end

      def json_parameters
        unless request.media_type == "application/json"
          raise InvalidRequest, "The request body must be application/json."
        end

        request.request_parameters
      end

      def page(scope, by: :created_at, direction: :asc)
        query = request.query_parameters
        size = page_size

        if query.key?("after")
          cursor = query["after"]
          anchor = scope.find_by(id: cursor) if cursor.is_a?(String) && UUID.match?(cursor)
          raise InvalidRequest, "after must identify a record in this collection." unless anchor

          comparison = direction == :desc ? "<" : ">"
          scope = scope.where("(#{by}, id) #{comparison} (?, ?)", anchor.public_send(by), anchor.id)
        end

        records = scope.order(by => direction, id: direction).limit(size + 1).to_a
        next_cursor = records[size - 1].id if records.length > size
        [records.first(size), next_cursor]
      end

      def page_size
        limit = request.query_parameters["limit"]
        return DEFAULT_PAGE_SIZE if limit.nil?

        unless limit.is_a?(String) && /\A[1-9][0-9]{0,2}\z/.match?(limit) && limit.to_i <= MAX_PAGE_SIZE
          raise InvalidRequest, "limit must be an integer from 1 to #{MAX_PAGE_SIZE}."
        end

        limit.to_i
      end

      def message_json(message)
        data = {
          id: message.id,
          conversation_id: message.conversation_id,
          client_message_id: message.client_message_id,
          sender_type: message.sender_type,
          body: message.body,
          created_at: message.created_at.iso8601(6)
        }
        data[:attachments] = message.attachments.map(&:public_json) if message.attachment_count.positive?
        data
      end

      def render_error(status, code, message)
        render json: { error: { code: code, message: message } }, status: status
      end

      def render_unauthorized
        response.headers["WWW-Authenticate"] = 'Bearer realm="helpdesk"'
        render_error(:unauthorized, "unauthorized", "Valid credentials are required.")
      end

      def render_invalid_request(error)
        render_error(:unprocessable_content, "invalid_request", error.message)
      end

      def render_invalid_json
        render_error(:bad_request, "invalid_json", "The request body must contain valid JSON.")
      end

      def render_not_found
        render_error(:not_found, "not_found", "The requested resource was not found.")
      end
    end
  end
end
