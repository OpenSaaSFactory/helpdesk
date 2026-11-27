class Workspace < ApplicationRecord
  has_many :memberships
  has_many :users, through: :memberships
  has_many :inboxes
  has_many :conversations

  validates :name, presence: true
end
