abort "Run this fixture against a development Compose project" unless Rails.env.development?

data = Workspace.transaction do
  suffix = SecureRandom.hex(6)
  workspace = Workspace.create!(name: "Browser support #{suffix}")
  other_workspace = Workspace.create!(name: "Browser isolation #{suffix}")
  inbox = Inbox.create!(workspace: workspace, name: "Web")
  password = SecureRandom.urlsafe_base64(24)
  agent = User.create!(email: "browser-#{suffix}@example.test", password: password)
  other_agent = User.create!(email: "isolation-#{suffix}@example.test", password: password)
  Membership.create!(workspace: workspace, user: agent, role: :admin)
  Membership.create!(workspace: other_workspace, user: other_agent, role: :agent)
  {
    workspace_id: workspace.id,
    other_workspace_id: other_workspace.id,
    inbox_id: inbox.id,
    agent_id: agent.id,
    email: agent.email,
    other_email: other_agent.email,
    password: password
  }
end

puts "HELPDESK_E2E_SEED=#{data.to_json}"
