class AttachmentUploadLimit < ApplicationRecord
  Limited = Class.new(StandardError)

  def self.consume!(access)
    time = Time.current.beginning_of_minute
    limits = {
      "workspace:#{access.workspace_id}" => 120,
      "#{access.uploader_type}:#{access.uploader_id}" => 20
    }

    transaction do
      insert_all(limits.keys.sort.map { |key| { bucket: key, window_start: time } }, unique_by: [:bucket, :window_start])
      buckets = where(bucket: limits.keys, window_start: time).order(:bucket).lock.to_a
      raise Limited if buckets.any? { |record| record.count >= limits.fetch(record.bucket) }

      where(id: buckets.map(&:id)).update_all("count = count + 1")
    end
  end
end
