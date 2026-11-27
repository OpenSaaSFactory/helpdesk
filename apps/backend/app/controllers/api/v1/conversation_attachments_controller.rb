module Api
  module V1
    class ConversationAttachmentsController < BaseController
      rescue_from ConversationAttachmentAccess::Unauthorized, with: :render_unauthorized
      rescue_from CreateVisitorMessage::ExpiredSession, with: :render_unauthorized
      rescue_from UploadConversationAttachment::Invalid, AttachmentFileFormat::Invalid, with: :render_invalid_request
      rescue_from AttachmentUploadLimit::Limited do
        response.headers["Retry-After"] = "60"
        render_error(:too_many_requests, "attachment_upload_limit", "업로드 한도에 도달했습니다. 잠시 후 다시 시도해 주세요.")
      end
      rescue_from UploadConversationAttachment::Conflict do |error|
        render_error(:conflict, "attachment_upload_conflict", error.message)
      end
      rescue_from UploadConversationAttachment::Unavailable do |error|
        render_error(:service_unavailable, "attachment_storage_unavailable", error.message)
      end

      def create
        unless request.media_type == "multipart/form-data"
          raise InvalidRequest, "The request body must be multipart/form-data."
        end

        fields = request.request_parameters
        access = ConversationAttachmentAccess.for_upload(
          token: bearer_token, audience: fields["audience"], workspace_id: fields["workspace_id"],
          conversation_id: fields["conversation_id"]
        )
        result = UploadConversationAttachment.call(access:, client_upload_id: fields["client_upload_id"], file: fields["file"])
        render json: { attachment: result.attachment.public_json }, status: result.created ? :created : :ok
      end

      def show
        attachment = ConversationAttachmentAccess.can_read!(bearer_token, path_id!(:attachment_id))
        preview = request.query_parameters["preview"] == "1"
        raise ActiveRecord::RecordNotFound if preview && !attachment.preview?

        response.headers["X-Content-Type-Options"] = "nosniff"
        response.headers["Content-Security-Policy"] = "sandbox"
        response.headers["Referrer-Policy"] = "no-referrer"
        send_data AttachmentStore.current.read(attachment.id, preview:),
          type: preview ? "image/jpeg" : attachment.content_type,
          disposition: preview ? "inline" : "attachment", filename: preview ? "preview.jpg" : attachment.filename
      rescue Errno::ENOENT
        raise ActiveRecord::RecordNotFound
      end
    end
  end
end
