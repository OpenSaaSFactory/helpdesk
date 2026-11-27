class Contact < ApplicationRecord
  belongs_to :workspace
  belongs_to :identity_source, optional: true
  has_many :conversations
  has_many :visitor_sessions

  validates :external_member_id, presence: true, length: { maximum: 255 }, if: :member?
  validates :name, length: { maximum: 120 }, allow_nil: true
  validates :email, length: { maximum: 254 }, allow_nil: true
  validates :phone, length: { maximum: 80 }, allow_nil: true

  def member?
    identity_source_id.present?
  end
end
