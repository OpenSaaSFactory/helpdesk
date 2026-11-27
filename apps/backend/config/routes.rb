Rails.application.routes.draw do
  get "/up", to: "rails/health#show"

  namespace :api do
    namespace :v1 do
      get "setup", to: "setup#show"
      post "setup", to: "setup#create"
      post "agent/sessions", to: "agent_sessions#create"
      get "agent/workspaces", to: "agent_workspaces#index"
      get "workspaces/:workspace_id/members", to: "agent_workspaces#members"
      get "workspaces/:workspace_id/inboxes", to: "inboxes#index"
      post "workspaces/:workspace_id/inboxes", to: "inboxes#create"
      get "workspaces/:workspace_id/invitations", to: "workspace_invitations#index"
      post "workspaces/:workspace_id/invitations", to: "workspace_invitations#create"
      delete "workspaces/:workspace_id/invitations/:id", to: "workspace_invitations#destroy"
      post "invitations/preview", to: "invitations#preview"
      post "invitations/accept", to: "invitations#accept"
      post "inboxes/:inbox_id/visitor_sessions", to: "visitor_sessions#create"
      get "visitor/conversation/messages", to: "visitor_messages#index"
      post "visitor/conversation/messages", to: "visitor_messages#create"
      get "workspaces/:workspace_id/conversations", to: "agent_conversations#index"
      patch "workspaces/:workspace_id/conversations/:conversation_id", to: "agent_conversations#update"
      get "workspaces/:workspace_id/conversations/:conversation_id/messages", to: "agent_conversations#messages"
      post "workspaces/:workspace_id/conversations/:conversation_id/messages", to: "agent_conversations#create_message"
      get "workspaces/:workspace_id/channel/actions", to: "channel_activity#actions"
      post "workspaces/:workspace_id/channel/actions", to: "channel_activity#create_action"
      get "workspaces/:workspace_id/channel/events", to: "channel_activity#events"
      post "channel/events", to: "channel_activity#ingest"
    end
  end
end
