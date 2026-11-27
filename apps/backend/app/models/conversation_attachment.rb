class ConversationAttachment < ApplicationRecord
  FILE_LIMIT = 10.megabytes
  MESSAGE_LIMIT = 25.megabytes
  MAX_COUNT = 5
  DRAFT_TTL = 24.hours

  belongs_to :workspace
  belongs_to :inbox
  belongs_to :conversation, optional: true
  belongs_to :message, optional: true

  scope :draft, -> { where(message_id: nil) }

  def preview?
    content_type.start_with?("image/")
  end

  def public_json
    { id:, filename:, content_type:, byte_size:, preview: preview? }
  end
end
