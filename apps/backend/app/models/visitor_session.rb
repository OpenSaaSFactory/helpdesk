class VisitorSession < ApplicationRecord
  include SessionToken

  TTL = 30.days

  belongs_to :workspace
  belongs_to :inbox
  has_one :conversation

  def self.issue!(inbox:)
    issue_token!(inbox: inbox, workspace_id: inbox.workspace_id, expires_in: TTL)
  end
end
