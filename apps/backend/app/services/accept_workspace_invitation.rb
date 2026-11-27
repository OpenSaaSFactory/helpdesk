class AcceptWorkspaceInvitation
  Forbidden = Class.new(StandardError)
  InvalidPassword = Class.new(StandardError)
  Result = Struct.new(:workspace_id, :session, :token, keyword_init: true)

  def self.call(invitation:, authenticated_user:, authorization_present:, password:)
    invitation.workspace.with_lock("FOR NO KEY UPDATE") do
      invitation.reload
      raise ActiveRecord::RecordNotFound unless invitation.pending?

      user = invited_user(invitation.email, authenticated_user, authorization_present, password)
      Membership.create_or_find_by!(workspace: invitation.workspace, user: user) do |membership|
        membership.role = invitation.role
      end
      invitation.update!(accepted_at: Time.current)
      session, token = AgentSession.issue!(user: user)

      Result.new(workspace_id: invitation.workspace_id, session: session, token: token)
    end
  end

  def self.invited_user(email, authenticated_user, authorization_present, password)
    existing_user = User.find_by(email: email)
    if authorization_present || existing_user
      raise Forbidden unless existing_user && existing_user == authenticated_user

      return existing_user
    end

    unless password.is_a?(String) && password.valid_encoding? && password.length >= 12 &&
        password.bytesize <= 72 && !password.include?("\0")
      raise InvalidPassword
    end

    # Another workspace can invite this address concurrently. Only let the
    # request that created the account proceed without signing in.
    user = User.create_or_find_by!(email: email) { |record| record.password = password }
    raise Forbidden unless user.previously_new_record?

    user
  end
  private_class_method :invited_user
end
