# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_11_27_000500) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "agent_sessions", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "user_id", null: false
    t.string "token_digest", limit: 64, null: false
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["token_digest"], name: "index_agent_sessions_on_token_digest", unique: true
    t.index ["user_id"], name: "index_agent_sessions_on_user_id"
  end

  create_table "channel_actions", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "workspace_id", null: false
    t.uuid "initiator_id", null: false
    t.uuid "request_id", null: false
    t.string "kind", null: false
    t.string "destination", null: false
    t.text "body"
    t.string "status", default: "dispatching", null: false
    t.string "provider_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["initiator_id"], name: "index_channel_actions_on_initiator_id"
    t.index ["workspace_id", "created_at", "id"], name: "index_channel_actions_on_workspace_id_and_created_at_and_id"
    t.index ["workspace_id", "request_id"], name: "index_channel_actions_on_workspace_id_and_request_id", unique: true
    t.check_constraint "kind::text = ANY (ARRAY['sms'::character varying::text, 'call'::character varying::text])", name: "channel_actions_valid_kind"
    t.check_constraint "status::text = ANY (ARRAY['dispatching'::character varying::text, 'accepted'::character varying::text, 'rejected'::character varying::text, 'unknown'::character varying::text])", name: "channel_actions_valid_status"
  end

  create_table "channel_events", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "workspace_id", null: false
    t.string "event_id", null: false
    t.datetime "occurred_at", null: false
    t.jsonb "payload", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["workspace_id", "created_at", "id"], name: "index_channel_events_on_workspace_id_and_created_at_and_id"
    t.index ["workspace_id", "event_id"], name: "index_channel_events_on_workspace_id_and_event_id", unique: true
  end

  create_table "contacts", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "workspace_id", null: false
    t.uuid "identity_source_id"
    t.string "external_member_id", limit: 255
    t.string "name", limit: 120
    t.string "email", limit: 254
    t.string "phone", limit: 80
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["workspace_id", "id"], name: "index_contacts_on_workspace_id_and_id", unique: true
    t.index ["workspace_id", "identity_source_id", "external_member_id"], name: "index_contacts_workspace_identity", unique: true
    t.check_constraint "(identity_source_id IS NULL) = (external_member_id IS NULL)", name: "contacts_identity_pair"
  end

  create_table "conversations", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "workspace_id", null: false
    t.uuid "inbox_id", null: false
    t.uuid "visitor_session_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "status", default: "open", null: false
    t.uuid "assignee_id"
    t.uuid "contact_id", null: false
    t.uuid "previous_conversation_id"
    t.index ["previous_conversation_id"], name: "index_conversations_on_previous_conversation_id", unique: true
    t.index ["visitor_session_id"], name: "index_conversations_on_visitor_session_id", unique: true
    t.index ["workspace_id", "assignee_id"], name: "index_conversations_on_workspace_id_and_assignee_id", where: "(assignee_id IS NOT NULL)"
    t.index ["workspace_id", "contact_id", "updated_at", "id"], name: "index_conversations_customer_history"
    t.index ["workspace_id", "created_at", "id"], name: "index_conversations_on_workspace_id_and_created_at_and_id"
    t.index ["workspace_id", "id"], name: "index_conversations_on_workspace_id_and_id", unique: true
    t.index ["workspace_id", "inbox_id", "contact_id", "id"], name: "index_conversations_customer_scope", unique: true
    t.index ["workspace_id", "inbox_id", "contact_id", "status", "updated_at", "id"], name: "index_conversations_customer_current"
    t.check_constraint "status::text = ANY (ARRAY['open'::character varying::text, 'resolved'::character varying::text])", name: "conversations_valid_status"
  end

  create_table "identity_sources", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "workspace_id", null: false
    t.string "name", limit: 120, null: false
    t.text "signing_key_ciphertext", null: false
    t.integer "key_version", default: 1, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["workspace_id", "id"], name: "index_identity_sources_on_workspace_id_and_id", unique: true
    t.check_constraint "key_version >= 1", name: "identity_sources_key_version_positive"
  end

  create_table "inboxes", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "workspace_id", null: false
    t.string "name", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.uuid "identity_source_id"
    t.index ["workspace_id", "id"], name: "index_inboxes_on_workspace_id_and_id", unique: true
  end

  create_table "installation_states", force: :cascade do |t|
    t.datetime "completed_at"
    t.check_constraint "id = 1", name: "installation_states_singleton"
  end

  create_table "memberships", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "workspace_id", null: false
    t.uuid "user_id", null: false
    t.string "role", default: "agent", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["user_id"], name: "index_memberships_on_user_id"
    t.index ["workspace_id", "user_id"], name: "index_memberships_on_workspace_id_and_user_id", unique: true
    t.check_constraint "role::text = ANY (ARRAY['admin'::character varying::text, 'agent'::character varying::text])", name: "memberships_valid_role"
  end

  create_table "messages", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "workspace_id", null: false
    t.uuid "conversation_id", null: false
    t.uuid "client_message_id", null: false
    t.string "sender_type", null: false
    t.text "body", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.uuid "sender_user_id"
    t.index ["conversation_id", "client_message_id"], name: "index_messages_visitor_retry", unique: true, where: "((sender_type)::text = 'visitor'::text)"
    t.index ["conversation_id", "created_at", "id"], name: "index_messages_on_conversation_id_and_created_at_and_id"
    t.index ["conversation_id", "sender_user_id", "client_message_id"], name: "index_messages_agent_retry", unique: true, where: "((sender_type)::text = 'agent'::text)"
    t.index ["sender_user_id"], name: "index_messages_on_sender_user_id"
    t.index ["workspace_id", "conversation_id", "id"], name: "index_messages_on_workspace_conversation_and_id", unique: true
    t.index ["workspace_id", "id"], name: "index_messages_on_workspace_id_and_id", unique: true
    t.check_constraint "char_length(body) >= 1 AND char_length(body) <= 4000", name: "messages_valid_body_length"
    t.check_constraint "sender_type::text = 'visitor'::text AND sender_user_id IS NULL OR sender_type::text = 'agent'::text AND sender_user_id IS NOT NULL", name: "messages_valid_sender_identity"
  end

  create_table "outbox_events", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "workspace_id", null: false
    t.uuid "message_id"
    t.string "event_type", null: false
    t.jsonb "payload", null: false
    t.datetime "published_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.uuid "conversation_id", null: false
    t.index ["created_at", "id"], name: "index_outbox_events_pending", where: "(published_at IS NULL)"
    t.index ["message_id", "event_type"], name: "index_outbox_events_on_message_id_and_event_type", unique: true
    t.index ["workspace_id", "conversation_id"], name: "index_outbox_events_on_workspace_id_and_conversation_id"
  end

  create_table "users", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.string "email", null: false
    t.string "password_digest", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["email"], name: "index_users_on_email", unique: true
  end

  create_table "visitor_sessions", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "workspace_id", null: false
    t.uuid "inbox_id", null: false
    t.string "token_digest", limit: 64, null: false
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.uuid "contact_id"
    t.uuid "current_conversation_id"
    t.datetime "revoked_at"
    t.index ["token_digest"], name: "index_visitor_sessions_on_token_digest", unique: true
    t.index ["workspace_id", "contact_id"], name: "index_visitor_sessions_contact"
    t.index ["workspace_id", "inbox_id", "contact_id", "id"], name: "index_visitor_sessions_customer_scope", unique: true
    t.index ["workspace_id", "inbox_id", "id"], name: "index_visitor_sessions_on_workspace_id_and_inbox_id_and_id", unique: true
    t.check_constraint "current_conversation_id IS NULL OR contact_id IS NOT NULL", name: "visitor_sessions_current_requires_contact"
  end

  create_table "workspace_invitations", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "workspace_id", null: false
    t.string "email", limit: 254, null: false
    t.string "role", default: "agent", null: false
    t.string "token_digest", limit: 64, null: false
    t.datetime "expires_at", null: false
    t.datetime "accepted_at"
    t.datetime "revoked_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["token_digest"], name: "index_workspace_invitations_on_token_digest", unique: true
    t.index ["workspace_id", "email"], name: "index_workspace_invitations_on_workspace_and_email"
    t.check_constraint "accepted_at IS NULL OR revoked_at IS NULL", name: "workspace_invitations_terminal_state"
    t.check_constraint "role::text = ANY (ARRAY['admin'::character varying::text, 'agent'::character varying::text])", name: "workspace_invitations_valid_role"
  end

  create_table "workspaces", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.string "name", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
  end

  add_foreign_key "agent_sessions", "users"
  add_foreign_key "channel_actions", "users", column: "initiator_id"
  add_foreign_key "channel_actions", "workspaces"
  add_foreign_key "channel_events", "workspaces"
  add_foreign_key "contacts", "identity_sources", column: ["workspace_id", "identity_source_id"], primary_key: ["workspace_id", "id"]
  add_foreign_key "contacts", "workspaces"
  add_foreign_key "conversations", "contacts", column: ["workspace_id", "contact_id"], primary_key: ["workspace_id", "id"]
  add_foreign_key "conversations", "conversations", column: ["workspace_id", "inbox_id", "contact_id", "previous_conversation_id"], primary_key: ["workspace_id", "inbox_id", "contact_id", "id"], name: "fk_conversations_previous_customer_scope"
  add_foreign_key "conversations", "memberships", column: ["workspace_id", "assignee_id"], primary_key: ["workspace_id", "user_id"]
  add_foreign_key "conversations", "visitor_sessions", column: ["workspace_id", "inbox_id", "contact_id", "visitor_session_id"], primary_key: ["workspace_id", "inbox_id", "contact_id", "id"], name: "fk_conversations_origin_customer_scope"
  add_foreign_key "conversations", "visitor_sessions", column: ["workspace_id", "inbox_id", "visitor_session_id"], primary_key: ["workspace_id", "inbox_id", "id"]
  add_foreign_key "identity_sources", "workspaces"
  add_foreign_key "inboxes", "identity_sources", column: ["workspace_id", "identity_source_id"], primary_key: ["workspace_id", "id"]
  add_foreign_key "inboxes", "workspaces"
  add_foreign_key "memberships", "users"
  add_foreign_key "memberships", "workspaces"
  add_foreign_key "messages", "conversations", column: ["workspace_id", "conversation_id"], primary_key: ["workspace_id", "id"]
  add_foreign_key "messages", "users", column: "sender_user_id"
  add_foreign_key "outbox_events", "conversations", column: ["workspace_id", "conversation_id"], primary_key: ["workspace_id", "id"]
  add_foreign_key "outbox_events", "messages", column: ["workspace_id", "conversation_id", "message_id"], primary_key: ["workspace_id", "conversation_id", "id"]
  add_foreign_key "visitor_sessions", "contacts", column: ["workspace_id", "contact_id"], primary_key: ["workspace_id", "id"]
  add_foreign_key "visitor_sessions", "conversations", column: ["workspace_id", "inbox_id", "contact_id", "current_conversation_id"], primary_key: ["workspace_id", "inbox_id", "contact_id", "id"], name: "fk_visitor_sessions_current_customer_scope"
  add_foreign_key "visitor_sessions", "inboxes", column: ["workspace_id", "inbox_id"], primary_key: ["workspace_id", "id"]
  add_foreign_key "workspace_invitations", "workspaces"
end
