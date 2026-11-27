class ConversationTimelineEntry < ApplicationRecord
  belongs_to :workspace
  belongs_to :conversation

  def self.record_assignment!(conversation, actor)
    previous_id, assignee_id = conversation.saved_change_to_assignee_id
    assignees = User.where(id: [previous_id, assignee_id].compact).index_by(&:id)
    conversation.timeline_entries.create!(
      workspace_id: conversation.workspace_id, author_user_id: actor&.id, kind: "assignment_changed",
      details: {
        author_name: actor&.email || "시스템",
        previous_assignee: person(assignees[previous_id]),
        assignee: person(assignees[assignee_id])
      }
    )
  end

  def self.person(user)
    { user_id: user.id, name: user.email } if user
  end

  def readonly?
    persisted? || super
  end

  def timeline_json
    common = { id: id, kind: kind, created_at: created_at.iso8601(6) }
    author = { user_id: author_user_id, name: details.fetch("author_name") }
    if kind == "internal_note"
      common.merge(
        body: body, author: author,
        mentions: details.fetch("mentions").map { |mention| mention.except("membership_id") }
      )
    else
      common.merge(actor: author, previous_assignee: details.fetch("previous_assignee"), assignee: details.fetch("assignee"))
    end
  end
end
