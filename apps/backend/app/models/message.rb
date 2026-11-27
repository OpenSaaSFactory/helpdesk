class Message < ApplicationRecord
  MAX_BODY_LENGTH = 4_000

  belongs_to :workspace
  belongs_to :conversation
  belongs_to :sender_user, class_name: "User", optional: true
  has_many :outbox_events
  has_many :attachments, -> { order(:position) }, class_name: "ConversationAttachment"

  validates :client_message_id, presence: true
  validates :body, length: { maximum: MAX_BODY_LENGTH }
  validates :body, presence: true, if: -> { attachment_count.zero? }
end
