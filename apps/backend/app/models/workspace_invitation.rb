require "digest"
require "securerandom"
require "uri"

class WorkspaceInvitation < ApplicationRecord
  TTL = 7.days
  AlreadyPending = Class.new(StandardError)
  AlreadyMember = Class.new(StandardError)

  belongs_to :workspace

  normalizes :email, with: ->(email) { User.normalize_value_for(:email, email) }
  validates :email, presence: true, format: { with: URI::MailTo::EMAIL_REGEXP }
  validates :role, inclusion: { in: Membership.roles.keys }

  scope :pending, -> { where(accepted_at: nil, revoked_at: nil).where("expires_at > ?", Time.current) }

  def self.issue!(workspace:, email:, role:)
    email = User.normalize_value_for(:email, email)
    workspace.with_lock("FOR NO KEY UPDATE") do
      if workspace.users.exists?(email: email)
        raise AlreadyMember
      end
      if pending.exists?(workspace: workspace, email: email)
        raise AlreadyPending
      end

      token = SecureRandom.urlsafe_base64(SessionToken::TOKEN_BYTES)
      invitation = create!(
        workspace: workspace, email: email, role: role,
        token_digest: Digest::SHA256.hexdigest(token), expires_at: TTL.from_now
      )
      [invitation, token]
    end
  end

  def self.find_pending!(token)
    unless token.is_a?(String) && token.ascii_only? && SessionToken::TOKEN_PATTERN.match?(token)
      raise ActiveRecord::RecordNotFound
    end

    pending.find_by!(token_digest: Digest::SHA256.hexdigest(token))
  end

  def status
    return "accepted" if accepted_at?
    return "revoked" if revoked_at?
    return "expired" if expires_at <= Time.current

    "pending"
  end

  def pending?
    status == "pending"
  end

  def revoke!
    workspace.with_lock("FOR NO KEY UPDATE") do
      reload
      next if revoked_at?
      raise ActiveRecord::RecordNotFound unless pending?

      update!(revoked_at: Time.current)
    end
  end
end
