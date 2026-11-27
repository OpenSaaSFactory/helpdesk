require "uri"

class User < ApplicationRecord
  has_secure_password

  has_many :memberships
  has_many :workspaces, through: :memberships
  has_many :agent_sessions

  normalizes :email, with: ->(email) { email.strip.downcase }
  validates :email, presence: true, format: { with: URI::MailTo::EMAIL_REGEXP }
end
