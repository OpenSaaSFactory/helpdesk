require "digest"

class UploadConversationAttachment
  Invalid = Class.new(StandardError)
  Conflict = Class.new(StandardError)
  Unavailable = Class.new(StandardError)
  Result = Data.define(:attachment, :created)

  SESSION_DRAFT_LIMIT = 64.megabytes
  WORKSPACE_DRAFT_LIMIT = 1.gigabyte

  def self.call(...)
    new(...).call
  end

  def initialize(access:, client_upload_id:, file:, store: AttachmentStore.current)
    @access = access
    @client_upload_id = client_upload_id
    @file = file
    @store = store
  end

  def call
    AttachmentUploadLimit.consume!(@access)
    metadata = inspect_file!
    result = reserve!(metadata)
    return result unless result.created

    attachment = result.attachment
    begin
      @store.stage do |directory|
        File.open(directory.join("original"), "wb", 0o600) { |output| IO.copy_stream(@file.tempfile, output) }
        AttachmentFileFormat.verify!(directory, attachment.content_type)
        attachment.with_lock do
          @store.publish(attachment.id, directory)
          attachment.update!(state: "ready")
        end
      end
      result
    rescue AttachmentFileFormat::Invalid, SystemCallError, IOError => error
      attachment.update!(state: "failed")
      raise error if error.is_a?(AttachmentFileFormat::Invalid)

      raise Unavailable, "파일 저장소에서 업로드를 완료하지 못했습니다."
    end
  end

  private

  def inspect_file!
    unless @client_upload_id.is_a?(String) && @client_upload_id.ascii_only? &&
        PersistConversationMessage::UUID_PATTERN.match?(@client_upload_id)
      raise Invalid, "client_upload_id must be a UUID."
    end
    unless @file.is_a?(ActionDispatch::Http::UploadedFile) && @file.size.between?(1, ConversationAttachment::FILE_LIMIT)
      raise Invalid, "0바이트보다 크고 10 MiB 이하인 파일을 선택해 주세요."
    end

    filename = @file.original_filename.to_s.scrub.unicode_normalize(:nfc).split(/[\\\/]/).last.to_s
    filename = filename.gsub(/[\p{Cc}\p{Cf}]/, "").strip
    raise Invalid, "파일명은 1자에서 180자까지 입력할 수 있습니다." unless filename.length.between?(1, 180)

    {
      filename:, content_type: AttachmentFileFormat.identify!(@file.tempfile, filename),
      byte_size: @file.size, checksum: Digest::SHA256.file(@file.path).hexdigest
    }
  end

  def reserve!(metadata)
    Workspace.find(@access.workspace_id).with_lock do
      existing = @access.owner_scope.lock.find_by(client_upload_id: @client_upload_id)
      if existing
        unless existing.attributes.symbolize_keys.slice(*metadata.keys) == metadata &&
            existing.inbox_id == @access.inbox_id && existing.conversation_id == @access.conversation_id
          raise Conflict, "이 업로드 식별자는 다른 파일에 사용되었습니다."
        end
        return Result.new(existing, false) if existing.state == "ready" && (existing.message_id || existing.expires_at.future?)
        raise Conflict, "파일을 검사 중입니다. 잠시 후 다시 시도해 주세요." if existing.state == "uploading" && existing.expires_at.future?

        @store.delete(existing.id)
        existing.destroy!
      end

      current = ConversationAttachment.draft.where(workspace_id: @access.workspace_id, state: ["uploading", "ready"])
      owner = current.where(uploader_type: @access.uploader_type, uploader_id: @access.uploader_id)
      if current.sum(:byte_size) + metadata[:byte_size] > WORKSPACE_DRAFT_LIMIT ||
          owner.sum(:byte_size) + metadata[:byte_size] > SESSION_DRAFT_LIMIT
        raise AttachmentUploadLimit::Limited
      end

      attachment = @access.owner_scope.create!(**metadata, inbox_id: @access.inbox_id,
        conversation_id: @access.conversation_id, client_upload_id: @client_upload_id, state: "uploading",
        expires_at: ConversationAttachment::DRAFT_TTL.from_now)
      Result.new(attachment, true)
    end
  end
end
