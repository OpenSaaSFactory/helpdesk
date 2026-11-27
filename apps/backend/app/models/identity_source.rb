class IdentitySource < ApplicationRecord
  belongs_to :workspace
  has_many :contacts
  has_many :inboxes

  validates :name, presence: true, length: { maximum: 120 }
  validates :signing_key_ciphertext, presence: true
end
