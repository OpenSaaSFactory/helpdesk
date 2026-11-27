class VisitorSession < ApplicationRecord
  include SessionToken

  TTL = 30.days
  MEMBER_TTL = 30.minutes

  belongs_to :workspace
  belongs_to :inbox
  belongs_to :contact, optional: true
  belongs_to :current_conversation, class_name: "Conversation", optional: true
  has_one :conversation

  def self.issue!(inbox:)
    issue_token!(inbox: inbox, workspace_id: inbox.workspace_id, expires_in: TTL)
  end

  def self.issue_member!(inbox:, contact:)
    unless contact.member? && contact.workspace_id == inbox.workspace_id && contact.identity_source_id == inbox.identity_source_id
      raise ActiveRecord::RecordNotFound
    end

    contact.with_lock do
      issue_token!(
        inbox: inbox, workspace_id: inbox.workspace_id, contact: contact, expires_in: MEMBER_TTL,
        current_conversation: MemberConversation.preferred(contact: contact, inbox_id: inbox.id)
      )
    end
  end

  def self.authenticate(token)
    session = super
    session if session&.active?
  end

  def member?
    contact&.member? || false
  end

  def active?
    return false if revoked_at? || expires_at <= Time.current

    !member? || contact.identity_source_id == inbox.identity_source_id
  end

  def revoke!
    with_lock { update!(revoked_at: Time.current) unless revoked_at? }
  end
end
