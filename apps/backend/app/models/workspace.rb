class Workspace < ApplicationRecord
  has_many :memberships
  has_many :users, through: :memberships
  has_many :inboxes
  has_many :conversations
  has_many :contacts
  has_many :identity_sources

  validates :name, presence: true
end
