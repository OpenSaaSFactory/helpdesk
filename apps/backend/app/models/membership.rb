class Membership < ApplicationRecord
  belongs_to :workspace
  belongs_to :user

  enum :role, { admin: "admin", agent: "agent" }, validate: true
end
