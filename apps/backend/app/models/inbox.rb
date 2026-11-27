class Inbox < ApplicationRecord
  belongs_to :workspace
  belongs_to :identity_source, optional: true
  has_many :visitor_sessions
  has_many :conversations

  validates :name, presence: true
end
