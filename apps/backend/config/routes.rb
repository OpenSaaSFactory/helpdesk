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
      patch "workspaces/:workspace_id/inboxes/:inbox_id/identity_source", to: "inboxes#identity_source"
      get "workspaces/:workspace_id/identity_sources", to: "identity_sources#index"
      post "workspaces/:workspace_id/identity_sources", to: "identity_sources#create"
      post "workspaces/:workspace_id/identity_sources/:source_id/rotate", to: "identity_sources#rotate"
      get "workspaces/:workspace_id/invitations", to: "workspace_invitations#index"
      post "workspaces/:workspace_id/invitations", to: "workspace_invitations#create"
      delete "workspaces/:workspace_id/invitations/:id", to: "workspace_invitations#destroy"
      post "invitations/preview", to: "invitations#preview"
      post "invitations/accept", to: "invitations#accept"
      post "inboxes/:inbox_id/visitor_sessions", to: "visitor_sessions#create"
      post "inboxes/:inbox_id/member_sessions", to: "member_sessions#create"
      delete "visitor/session", to: "member_sessions#destroy"
      post "visitor/conversations", to: "visitor_messages#start_conversation"
      get "visitor/conversation/messages", to: "visitor_messages#index"
      post "visitor/conversation/messages", to: "visitor_messages#create"
      get "workspaces/:workspace_id/conversations", to: "agent_conversations#index"
      patch "workspaces/:workspace_id/conversations/:conversation_id", to: "agent_conversations#update"
      get "workspaces/:workspace_id/conversations/:conversation_id/customer", to: "agent_conversations#customer"
      get "workspaces/:workspace_id/conversations/:conversation_id/messages", to: "agent_conversations#messages"
      post "workspaces/:workspace_id/conversations/:conversation_id/messages", to: "agent_conversations#create_message"
      get "workspaces/:workspace_id/channel/actions", to: "channel_activity#actions"
      post "workspaces/:workspace_id/channel/actions", to: "channel_activity#create_action"
      get "workspaces/:workspace_id/channel/events", to: "channel_activity#events"
      post "channel/events", to: "channel_activity#ingest"
    end
  end
end
