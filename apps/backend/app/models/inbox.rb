class Inbox < ApplicationRecord
  belongs_to :workspace
  has_many :visitor_sessions
  has_many :conversations

  validates :name, presence: true
end
