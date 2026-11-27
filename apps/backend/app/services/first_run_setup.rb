class FirstRunSetup
  Disabled = Class.new(StandardError)
  InvalidToken = Class.new(StandardError)
  AlreadyCompleted = Class.new(StandardError)
  InvalidInput = Class.new(StandardError)

  MIN_SETUP_TOKEN_LENGTH = 43
  MAX_SETUP_TOKEN_LENGTH = 512
  DEFAULT_INBOX_NAME = "웹 상담"

  def self.available?
    configured_token.present? && !InstallationState.completed?
  end

  def self.configured_token
    token = ENV["HELPDESK_SETUP_TOKEN"]
    return unless token&.bytesize&.between?(MIN_SETUP_TOKEN_LENGTH, MAX_SETUP_TOKEN_LENGTH)
    return unless token.ascii_only? && token.match?(/\A[A-Za-z0-9_-]+\z/)

    token
  end
  private_class_method :configured_token

  def self.create!(setup_token:, workspace_name:, email:, password:)
    expected_token = configured_token
    raise Disabled unless expected_token
    unless setup_token.is_a?(String) && ActiveSupport::SecurityUtils.secure_compare(setup_token, expected_token)
      raise InvalidToken
    end

    InstallationState.transaction(requires_new: true) do
      state = InstallationState.find_or_create_by!(id: InstallationState::SINGLETON_ID)
      state.lock!
      raise AlreadyCompleted if InstallationState.completed?

      validate!(workspace_name: workspace_name, email: email, password: password)
      workspace = Workspace.create!(name: workspace_name.strip)
      admin = User.create!(email: email, password: password)
      Membership.create!(workspace: workspace, user: admin, role: :admin)
      inbox = Inbox.create!(workspace: workspace, name: DEFAULT_INBOX_NAME)
      session, token = AgentSession.issue!(user: admin)
      state.update!(completed_at: Time.current)

      { session: session, token: token, workspace_id: workspace.id, inbox_id: inbox.id }
    end
  end

  def self.validate!(workspace_name:, email:, password:)
    unless workspace_name.is_a?(String) && workspace_name.valid_encoding? && !workspace_name.include?("\0") &&
        workspace_name.strip.present? && workspace_name.strip.length <= 120
      raise InvalidInput, "Enter a workspace name of up to 120 characters."
    end

    unless email.is_a?(String) && email.valid_encoding? && email.bytesize <= 254 && !email.include?("\0")
      raise InvalidInput, "Enter a valid email address."
    end

    unless password.is_a?(String) && password.valid_encoding? && password.length >= 12 &&
        password.bytesize <= 72 && !password.include?("\0")
      raise InvalidInput, "Use at least 12 characters and no more than 72 bytes for the password."
    end
  end
  private_class_method :validate!
end
