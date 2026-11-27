class Conversation < ApplicationRecord
  belongs_to :workspace
  belongs_to :inbox
  belongs_to :visitor_session, optional: true
  belongs_to :contact
  belongs_to :previous_conversation, class_name: "Conversation", optional: true
  belongs_to :assignee, class_name: "User", optional: true
  belongs_to :team, optional: true
  has_many :messages
  has_many :timeline_entries, class_name: "ConversationTimelineEntry"
  has_many :conversation_tag_links
  has_many :conversation_tags, -> { order(:normalized_name, :id) }, through: :conversation_tag_links
  has_many :outbox_events

  enum :status, { open: "open", resolved: "resolved" }, validate: true
end
