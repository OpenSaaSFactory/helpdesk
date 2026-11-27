require "fileutils"
require "tmpdir"

class AttachmentStore
  def self.current
    factory = Rails.configuration.x.attachment_store
    return factory.call if factory

    Local.new(ENV.fetch("HELPDESK_ATTACHMENT_ROOT", Rails.root.join("storage/attachments").to_s))
  end

  class Local
    def initialize(root)
      @root = Pathname.new(root)
    end

    def stage
      staging = @root.join("staging")
      FileUtils.mkdir_p(staging, mode: 0o700)
      Dir.mktmpdir("upload-", staging.to_s) do |directory|
        payload = Pathname.new(directory).join("payload")
        payload.mkdir(0o700)
        yield payload
      end
    end

    def publish(id, directory)
      FileUtils.mkdir_p(@root.join("files"), mode: 0o700)
      directory.children.each { |file| File.open(file, "rb", &:fsync) }
      File.rename(directory, object_directory(id))
    end

    def read(id, preview:)
      object_directory(id).join(preview ? "preview.jpg" : "original").binread
    end

    def delete(id)
      FileUtils.remove_entry_secure(object_directory(id))
    rescue Errno::ENOENT
      nil
    end

    def prune_orphans(cutoff)
      @root.join("files").glob("*").each_slice(100) do |paths|
        old = paths.select { |entry| stale_directory?(entry, cutoff) }
        existing = ConversationAttachment.where(id: old.map { |entry| entry.basename.to_s }).pluck(:id).to_set
        old.each { |entry| delete(entry.basename.to_s) unless existing.include?(entry.basename.to_s) }
      end
      @root.join("staging").glob("upload-*").each do |entry|
        FileUtils.remove_entry_secure(entry) if entry.directory? && entry.mtime < cutoff
      rescue Errno::ENOENT
        next
      end
    end

    private

    def stale_directory?(entry, cutoff)
      entry.directory? && entry.mtime < cutoff
    rescue Errno::ENOENT
      false
    end

    def object_directory(id)
      @root.join("files", id)
    end
  end
end
