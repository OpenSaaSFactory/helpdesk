class SavedReply < ApplicationRecord
  MAX_NAME_LENGTH = 120
  MAX_SHORTCUT_LENGTH = 64

  belongs_to :workspace

  validates :name, presence: true, length: { maximum: MAX_NAME_LENGTH }
  validates :shortcut, format: { with: /\A[a-z0-9_-]{1,#{MAX_SHORTCUT_LENGTH}}\z/ }
  validates :body, presence: true, length: { maximum: Message::MAX_BODY_LENGTH }
end
