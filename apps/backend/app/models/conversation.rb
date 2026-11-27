class Conversation < ApplicationRecord
  belongs_to :workspace
  belongs_to :inbox
  belongs_to :visitor_session
  belongs_to :assignee, class_name: "User", optional: true
  has_many :messages
  has_many :outbox_events

  enum :status, { open: "open", resolved: "resolved" }, validate: true
end
