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

ActiveRecord::Schema[8.1].define(version: 2026_11_27_002700) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"
  enable_extension "pg_trgm"

  create_table "agent_notifications", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "workspace_id", null: false
    t.uuid "conversation_id", null: false
    t.uuid "membership_id", null: false
    t.uuid "outbox_event_id", null: false
    t.string "kind", null: false
    t.datetime "read_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.uuid "timeline_entry_id"
    t.index ["outbox_event_id", "membership_id"], name: "index_agent_notifications_on_outbox_event_id_and_membership_id", unique: true
    t.index ["workspace_id", "conversation_id", "timeline_entry_id"], name: "index_agent_notifications_timeline_entry", where: "(timeline_entry_id IS NOT NULL)"
    t.index ["workspace_id", "membership_id", "created_at", "id"], name: "index_agent_notifications_inbox"
    t.index ["workspace_id", "membership_id"], name: "index_agent_notifications_unread", where: "(read_at IS NULL)"
    t.check_constraint "(kind::text = 'conversation_mentioned'::text) = (timeline_entry_id IS NOT NULL)", name: "agent_notifications_valid_timeline_link"
    t.check_constraint "kind::text = ANY (ARRAY['conversation_started'::character varying, 'conversation_reopened'::character varying, 'customer_message'::character varying, 'conversation_assigned'::character varying, 'conversation_mentioned'::character varying, 'conversation_routed'::character varying, 'conversation_unsnoozed'::character varying]::text[])", name: "agent_notifications_valid_kind"
  end

  create_table "agent_push_deliveries", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "agent_notification_id", null: false
    t.uuid "agent_push_subscription_id", null: false
    t.string "status", default: "pending", null: false
    t.integer "attempts", default: 0, null: false
    t.datetime "next_attempt_at", null: false
    t.datetime "sent_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["agent_notification_id", "agent_push_subscription_id"], name: "index_agent_push_deliveries_identity", unique: true
    t.index ["agent_push_subscription_id"], name: "index_agent_push_deliveries_on_agent_push_subscription_id"
    t.index ["next_attempt_at", "id"], name: "index_agent_push_deliveries_due", where: "((status)::text = 'pending'::text)"
    t.check_constraint "status::text = ANY (ARRAY['pending'::character varying::text, 'delivered'::character varying::text, 'skipped'::character varying::text, 'failed'::character varying::text])", name: "agent_push_deliveries_valid_status"
  end

  create_table "agent_push_subscriptions", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "agent_session_id", null: false
    t.text "endpoint", null: false
    t.string "endpoint_digest", limit: 64, null: false
    t.string "p256dh", limit: 88, null: false
    t.string "push_auth", limit: 24, null: false
    t.datetime "expires_at"
    t.datetime "revoked_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["agent_session_id"], name: "index_agent_push_subscriptions_on_agent_session_id"
    t.index ["endpoint_digest"], name: "index_agent_push_subscriptions_on_endpoint_digest", unique: true
  end

  create_table "agent_sessions", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "user_id", null: false
    t.string "token_digest", limit: 64, null: false
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["token_digest"], name: "index_agent_sessions_on_token_digest", unique: true
    t.index ["user_id"], name: "index_agent_sessions_on_user_id"
  end

  create_table "attachment_upload_limits", force: :cascade do |t|
    t.string "bucket", null: false
    t.datetime "window_start", null: false
    t.integer "count", default: 0, null: false
    t.index ["bucket", "window_start"], name: "index_attachment_upload_limits_on_bucket_and_window_start", unique: true
    t.index ["window_start"], name: "index_attachment_upload_limits_on_window_start"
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
    t.index "lower(NORMALIZE(name)) gin_trgm_ops", name: "index_contacts_on_searchable_name", using: :gin
    t.index ["workspace_id", "id"], name: "index_contacts_on_workspace_id_and_id", unique: true
    t.index ["workspace_id", "identity_source_id", "external_member_id"], name: "index_contacts_workspace_identity", unique: true
    t.check_constraint "(identity_source_id IS NULL) = (external_member_id IS NULL)", name: "contacts_identity_pair"
  end

  create_table "conversation_attachments", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "workspace_id", null: false
    t.uuid "inbox_id", null: false
    t.uuid "conversation_id"
    t.uuid "message_id"
    t.uuid "uploader_id", null: false
    t.uuid "client_upload_id", null: false
    t.string "uploader_type", null: false
    t.string "filename", null: false
    t.string "content_type", null: false
    t.string "checksum", null: false
    t.integer "byte_size", null: false
    t.integer "position", limit: 2
    t.string "state", null: false
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["expires_at"], name: "index_attachments_on_draft_expiry", where: "(message_id IS NULL)"
    t.index ["message_id", "position"], name: "index_attachments_on_message_position", unique: true, where: "(message_id IS NOT NULL)"
    t.index ["workspace_id", "uploader_type", "uploader_id", "client_upload_id"], name: "index_attachments_on_upload_attempt", unique: true
    t.index ["workspace_id", "uploader_type", "uploader_id"], name: "index_attachments_on_draft_owner", where: "(message_id IS NULL)"
    t.check_constraint "byte_size >= 1 AND byte_size <= 10485760", name: "attachments_valid_byte_size"
    t.check_constraint "message_id IS NULL AND \"position\" IS NULL OR message_id IS NOT NULL AND conversation_id IS NOT NULL AND \"position\" IS NOT NULL AND \"position\" >= 1 AND \"position\" <= 5 AND state::text = 'ready'::text", name: "attachments_valid_link"
    t.check_constraint "state::text = ANY (ARRAY['uploading'::character varying, 'ready'::character varying, 'failed'::character varying]::text[])", name: "attachments_valid_state"
    t.check_constraint "uploader_type::text = ANY (ARRAY['agent'::character varying, 'visitor'::character varying, 'return'::character varying]::text[])", name: "attachments_valid_uploader_type"
  end

  create_table "conversation_reads", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "workspace_id", null: false
    t.uuid "conversation_id", null: false
    t.uuid "user_id", null: false
    t.bigint "last_read_position", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["conversation_id", "last_read_position"], name: "index_conversation_reads_on_message_position"
    t.index ["workspace_id", "user_id", "conversation_id"], name: "index_conversation_reads_on_agent_conversation", unique: true
  end

  create_table "conversation_tag_links", id: false, force: :cascade do |t|
    t.uuid "workspace_id", null: false
    t.uuid "conversation_id", null: false
    t.uuid "conversation_tag_id", null: false
    t.index ["conversation_id", "conversation_tag_id"], name: "index_conversation_tag_links_pair", unique: true
    t.index ["workspace_id", "conversation_tag_id", "conversation_id"], name: "index_conversation_tag_links_filter"
  end

  create_table "conversation_tags", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "workspace_id", null: false
    t.string "name", limit: 64, null: false
    t.string "normalized_name", null: false
    t.datetime "archived_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["workspace_id", "id"], name: "index_conversation_tags_on_workspace_id_and_id", unique: true
    t.index ["workspace_id", "normalized_name"], name: "index_conversation_tags_on_workspace_id_and_normalized_name", unique: true
  end

  create_table "conversation_timeline_entries", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "workspace_id", null: false
    t.uuid "conversation_id", null: false
    t.uuid "author_user_id"
    t.string "kind", null: false
    t.uuid "client_request_id"
    t.text "body"
    t.jsonb "details", null: false
    t.datetime "created_at", null: false
    t.index ["conversation_id", "author_user_id", "client_request_id"], name: "index_conversation_timeline_entries_request", unique: true, where: "(client_request_id IS NOT NULL)"
    t.index ["conversation_id", "created_at", "id"], name: "index_conversation_timeline_entries_order"
    t.index ["workspace_id", "conversation_id", "id"], name: "index_conversation_timeline_entries_scope", unique: true
    t.check_constraint "kind::text <> 'internal_note'::text OR author_user_id IS NOT NULL", name: "conversation_timeline_notes_require_author"
    t.check_constraint "kind::text = 'internal_note'::text AND client_request_id IS NOT NULL AND body IS NOT NULL AND char_length(body) >= 1 AND char_length(body) <= 4000 OR kind::text = 'assignment_changed'::text AND client_request_id IS NULL AND body IS NULL", name: "conversation_timeline_entries_valid_kind_and_fields"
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
    t.datetime "last_customer_message_at"
    t.bigint "last_customer_message_position", default: 0, null: false
    t.bigint "legacy_read_position", default: 0, null: false
    t.bigint "customer_read_reply_position", default: 0, null: false
    t.uuid "team_id"
    t.datetime "team_entered_at"
    t.datetime "snoozed_until"
    t.uuid "snooze_reservation_id"
    t.index "workspace_id, COALESCE(last_customer_message_at, created_at), id", name: "index_conversations_on_workspace_and_customer_activity"
    t.index ["previous_conversation_id"], name: "index_conversations_on_previous_conversation_id", unique: true
    t.index ["snoozed_until", "id"], name: "index_conversations_due_snoozes", where: "(snoozed_until IS NOT NULL)"
    t.index ["visitor_session_id"], name: "index_conversations_on_visitor_session_id", unique: true
    t.index ["workspace_id", "assignee_id"], name: "index_conversations_on_workspace_id_and_assignee_id", where: "(assignee_id IS NOT NULL)"
    t.index ["workspace_id", "contact_id", "updated_at", "id"], name: "index_conversations_customer_history"
    t.index ["workspace_id", "created_at", "id"], name: "index_conversations_on_workspace_id_and_created_at_and_id"
    t.index ["workspace_id", "id"], name: "index_conversations_on_workspace_id_and_id", unique: true
    t.index ["workspace_id", "inbox_id", "contact_id", "id"], name: "index_conversations_customer_scope", unique: true
    t.index ["workspace_id", "inbox_id", "contact_id", "status", "updated_at", "id"], name: "index_conversations_customer_current"
    t.index ["workspace_id", "inbox_id", "id"], name: "index_conversations_on_attachment_scope", unique: true
    t.index ["workspace_id", "team_id", "team_entered_at", "id"], name: "index_conversations_automatic_routing_queue", where: "(((status)::text = 'open'::text) AND (assignee_id IS NULL) AND (snoozed_until IS NULL) AND (team_id IS NOT NULL))"
    t.index ["workspace_id", "team_id"], name: "index_conversations_team_queue", where: "(team_id IS NOT NULL)"
    t.check_constraint "(team_id IS NULL) = (team_entered_at IS NULL)", name: "conversations_valid_team_entry"
    t.check_constraint "customer_read_reply_position >= 0", name: "conversations_customer_read_reply_nonnegative"
    t.check_constraint "legacy_read_position >= 0 AND last_customer_message_position >= legacy_read_position AND (last_customer_message_position = 0) = (last_customer_message_at IS NULL)", name: "conversations_customer_message_positions_valid"
    t.check_constraint "snoozed_until IS NULL AND snooze_reservation_id IS NULL OR status::text = 'open'::text AND snoozed_until IS NOT NULL AND snooze_reservation_id IS NOT NULL", name: "conversations_valid_snooze"
    t.check_constraint "status::text = ANY (ARRAY['open'::character varying::text, 'resolved'::character varying::text])", name: "conversations_valid_status"
  end

  create_table "customer_email_challenges", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "customer_reply_preference_id", null: false
    t.bigint "generation", null: false
    t.string "purpose", null: false
    t.uuid "subject", null: false
    t.text "email_ciphertext"
    t.string "email_digest", limit: 64, null: false
    t.text "code_ciphertext"
    t.string "code_digest", limit: 64, null: false
    t.datetime "expires_at", null: false
    t.datetime "used_at"
    t.datetime "invalidated_at"
    t.integer "attempts", default: 0, null: false
    t.string "delivery_status", default: "pending", null: false
    t.integer "send_attempts", default: 0, null: false
    t.datetime "next_attempt_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["customer_reply_preference_id", "purpose", "subject", "created_at"], name: "index_reply_challenges_subject"
    t.index ["expires_at"], name: "index_customer_email_challenges_on_expires_at"
    t.index ["next_attempt_at", "id"], name: "index_reply_challenges_due", where: "((delivery_status)::text = 'pending'::text)"
    t.check_constraint "(purpose::text = ANY (ARRAY['consent'::character varying, 'return'::character varying]::text[])) AND generation >= 0 AND attempts >= 0 AND attempts <= 5 AND send_attempts >= 0", name: "reply_challenges_scope_valid"
    t.check_constraint "delivery_status::text = ANY (ARRAY['pending'::character varying, 'sending'::character varying, 'accepted'::character varying, 'failed'::character varying, 'unknown'::character varying]::text[])", name: "reply_challenges_delivery_status_valid"
  end

  create_table "customer_email_rate_limits", force: :cascade do |t|
    t.string "key_digest", limit: 64, null: false
    t.datetime "window_start", null: false
    t.integer "count", default: 0, null: false
    t.index ["key_digest", "window_start"], name: "index_customer_email_rate_limits_key", unique: true
    t.index ["window_start"], name: "index_customer_email_rate_limits_on_window_start"
    t.check_constraint "count >= 0", name: "customer_email_rate_limits_count_valid"
  end

  create_table "customer_reply_accesses", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "customer_reply_preference_id", null: false
    t.uuid "delivery_id", null: false
    t.bigint "generation", null: false
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["customer_reply_preference_id"], name: "index_customer_reply_accesses_on_customer_reply_preference_id"
    t.index ["delivery_id"], name: "index_customer_reply_accesses_on_delivery_id", unique: true
    t.check_constraint "generation >= 0", name: "customer_reply_access_generation_nonnegative"
  end

  create_table "customer_reply_deliveries", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "customer_reply_preference_id", null: false
    t.uuid "outbox_event_id", null: false
    t.bigint "generation", null: false
    t.bigint "first_reply_position", null: false
    t.bigint "latest_reply_position", null: false
    t.string "status", default: "pending", null: false
    t.integer "attempts", default: 0, null: false
    t.datetime "next_attempt_at", null: false
    t.datetime "sending_started_at"
    t.datetime "accepted_at"
    t.boolean "waiting_for_presence", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["customer_reply_preference_id", "generation", "first_reply_position"], name: "index_customer_reply_deliveries_on_unread_span", unique: true
    t.index ["next_attempt_at"], name: "index_customer_reply_deliveries_pending", where: "((status)::text = 'pending'::text)"
    t.index ["outbox_event_id"], name: "index_customer_reply_deliveries_on_outbox_event_id", unique: true
    t.index ["sending_started_at"], name: "index_customer_reply_deliveries_sending", where: "((status)::text = 'sending'::text)"
    t.check_constraint "first_reply_position > 0 AND latest_reply_position >= first_reply_position AND attempts >= 0", name: "customer_reply_deliveries_valid_progress"
    t.check_constraint "status::text = ANY (ARRAY['pending'::character varying, 'excluded'::character varying, 'sending'::character varying, 'accepted'::character varying, 'failed'::character varying, 'unknown'::character varying]::text[])", name: "customer_reply_deliveries_valid_status"
  end

  create_table "customer_reply_preferences", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "workspace_id", null: false
    t.uuid "inbox_id", null: false
    t.uuid "contact_id", null: false
    t.uuid "conversation_id", null: false
    t.text "email_ciphertext"
    t.string "email_digest", limit: 64
    t.datetime "enabled_at"
    t.datetime "revoked_at"
    t.bigint "generation", default: 0, null: false
    t.bigint "enabled_after_position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["conversation_id"], name: "index_customer_reply_preferences_on_conversation_id", unique: true
    t.check_constraint "(email_ciphertext IS NULL) = (email_digest IS NULL)", name: "reply_preferences_email_pair"
    t.check_constraint "enabled_at IS NULL OR revoked_at IS NOT NULL OR email_ciphertext IS NOT NULL", name: "reply_preferences_enabled_email_present"
    t.check_constraint "generation >= 0 AND enabled_after_position >= 0", name: "reply_preferences_positions_valid"
  end

  create_table "customer_reply_presences", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "conversation_id", null: false
    t.uuid "visitor_session_id"
    t.uuid "customer_reply_session_id"
    t.uuid "tab_id", null: false
    t.bigint "sequence", null: false
    t.datetime "active_until"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["conversation_id", "active_until"], name: "idx_on_conversation_id_active_until_58db8e5010", where: "(active_until IS NOT NULL)"
    t.index ["conversation_id", "tab_id"], name: "index_customer_reply_presences_on_conversation_id_and_tab_id", unique: true
    t.index ["customer_reply_session_id"], name: "index_customer_reply_presences_on_customer_reply_session_id"
    t.index ["updated_at"], name: "index_customer_reply_presences_on_updated_at"
    t.index ["visitor_session_id"], name: "index_customer_reply_presences_on_visitor_session_id"
    t.check_constraint "num_nonnulls(visitor_session_id, customer_reply_session_id) = 1", name: "customer_reply_presence_one_session"
    t.check_constraint "sequence > 0", name: "customer_reply_presence_sequence_positive"
  end

  create_table "customer_reply_sessions", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "customer_reply_access_id", null: false
    t.string "token_digest", limit: 64, null: false
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["customer_reply_access_id"], name: "index_customer_reply_sessions_on_customer_reply_access_id"
    t.index ["token_digest"], name: "index_customer_reply_sessions_on_token_digest", unique: true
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
    t.boolean "customer_reply_notifications_enabled", default: false, null: false
    t.string "customer_reply_return_url", limit: 2048
    t.uuid "default_team_id"
    t.boolean "business_hours_enabled", default: false, null: false
    t.string "business_hours_timezone"
    t.jsonb "business_hours_schedule", default: {}, null: false
    t.index ["workspace_id", "default_team_id"], name: "index_inboxes_on_workspace_id_and_default_team_id", where: "(default_team_id IS NOT NULL)"
    t.index ["workspace_id", "id"], name: "index_inboxes_on_workspace_id_and_id", unique: true
    t.check_constraint "NOT business_hours_enabled OR business_hours_timezone IS NOT NULL", name: "inboxes_enabled_business_hours_timezone"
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
    t.integer "routing_capacity", default: 5, null: false
    t.datetime "last_auto_assigned_at"
    t.index ["user_id"], name: "index_memberships_on_user_id"
    t.index ["workspace_id", "id"], name: "index_memberships_on_workspace_id_and_id", unique: true
    t.index ["workspace_id", "user_id"], name: "index_memberships_on_workspace_id_and_user_id", unique: true
    t.check_constraint "role::text = ANY (ARRAY['admin'::character varying::text, 'agent'::character varying::text])", name: "memberships_valid_role"
    t.check_constraint "routing_capacity >= 0 AND routing_capacity <= 100", name: "memberships_valid_routing_capacity"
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
    t.bigint "position", null: false
    t.integer "attachment_count", limit: 2, default: 0, null: false
    t.index "lower(NORMALIZE(body)) gin_trgm_ops", name: "index_messages_on_searchable_body", using: :gin
    t.index ["conversation_id", "client_message_id"], name: "index_messages_visitor_retry", unique: true, where: "((sender_type)::text = 'visitor'::text)"
    t.index ["conversation_id", "created_at", "id"], name: "index_messages_on_conversation_id_and_created_at_and_id"
    t.index ["conversation_id", "position"], name: "index_messages_on_conversation_and_customer_position", where: "((sender_type)::text = 'visitor'::text)"
    t.index ["conversation_id", "position"], name: "index_messages_on_conversation_id_and_position", unique: true
    t.index ["conversation_id", "sender_user_id", "client_message_id"], name: "index_messages_agent_retry", unique: true, where: "((sender_type)::text = 'agent'::text)"
    t.index ["sender_user_id"], name: "index_messages_on_sender_user_id"
    t.index ["workspace_id", "conversation_id", "id"], name: "index_messages_on_workspace_conversation_and_id", unique: true
    t.index ["workspace_id", "id"], name: "index_messages_on_workspace_id_and_id", unique: true
    t.check_constraint "\"position\" > 0", name: "messages_position_positive"
    t.check_constraint "attachment_count >= 0 AND attachment_count <= 5", name: "messages_valid_attachment_count"
    t.check_constraint "char_length(body) <= 4000 AND (char_length(body) >= 1 OR attachment_count >= 1)", name: "messages_valid_body_length"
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
    t.uuid "conversation_id"
    t.index ["created_at", "id"], name: "index_outbox_events_pending", where: "(published_at IS NULL)"
    t.index ["message_id", "event_type"], name: "index_outbox_events_on_message_id_and_event_type", unique: true
    t.index ["workspace_id", "conversation_id"], name: "index_outbox_events_on_workspace_id_and_conversation_id"
    t.check_constraint "event_type::text ~~ 'workspace.%'::text AND conversation_id IS NULL AND message_id IS NULL OR event_type::text !~~ 'workspace.%'::text AND conversation_id IS NOT NULL", name: "outbox_events_valid_scope"
  end

  create_table "saved_replies", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "workspace_id", null: false
    t.string "name", limit: 120, null: false
    t.string "shortcut", limit: 64, null: false
    t.text "body", null: false
    t.datetime "archived_at"
    t.integer "lock_version", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["workspace_id", "name", "id"], name: "index_saved_replies_on_workspace_id_and_name_and_id"
    t.index ["workspace_id", "shortcut"], name: "index_saved_replies_on_workspace_id_and_shortcut", unique: true
    t.check_constraint "char_length(body) >= 1 AND char_length(body) <= 4000", name: "saved_replies_valid_body_length"
    t.check_constraint "shortcut::text ~ '^[a-z0-9_-]{1,64}$'::text", name: "saved_replies_valid_shortcut"
  end

  create_table "team_memberships", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "workspace_id", null: false
    t.uuid "team_id", null: false
    t.uuid "membership_id", null: false
    t.boolean "auto_assign", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["team_id", "membership_id"], name: "index_team_memberships_on_team_id_and_membership_id", unique: true
    t.index ["workspace_id", "membership_id"], name: "index_team_memberships_on_workspace_id_and_membership_id"
  end

  create_table "teams", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "workspace_id", null: false
    t.string "name", limit: 120, null: false
    t.boolean "auto_assign", default: false, null: false
    t.datetime "archived_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index "workspace_id, lower((name)::text)", name: "index_active_teams_on_workspace_and_name", unique: true, where: "(archived_at IS NULL)"
    t.index ["workspace_id", "id"], name: "index_teams_on_workspace_id_and_id", unique: true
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

  add_foreign_key "agent_notifications", "conversation_timeline_entries", column: ["workspace_id", "conversation_id", "timeline_entry_id"], primary_key: ["workspace_id", "conversation_id", "id"], on_delete: :cascade
  add_foreign_key "agent_notifications", "conversations", column: ["workspace_id", "conversation_id"], primary_key: ["workspace_id", "id"], on_delete: :cascade
  add_foreign_key "agent_notifications", "memberships", column: ["workspace_id", "membership_id"], primary_key: ["workspace_id", "id"], on_delete: :cascade
  add_foreign_key "agent_notifications", "outbox_events", on_delete: :cascade
  add_foreign_key "agent_push_deliveries", "agent_notifications", on_delete: :cascade
  add_foreign_key "agent_push_deliveries", "agent_push_subscriptions", on_delete: :cascade
  add_foreign_key "agent_push_subscriptions", "agent_sessions", on_delete: :cascade
  add_foreign_key "agent_sessions", "users"
  add_foreign_key "channel_actions", "users", column: "initiator_id"
  add_foreign_key "channel_actions", "workspaces"
  add_foreign_key "channel_events", "workspaces"
  add_foreign_key "contacts", "identity_sources", column: ["workspace_id", "identity_source_id"], primary_key: ["workspace_id", "id"]
  add_foreign_key "contacts", "workspaces"
  add_foreign_key "conversation_attachments", "conversations", column: ["workspace_id", "inbox_id", "conversation_id"], primary_key: ["workspace_id", "inbox_id", "id"], name: "fk_attachments_conversation_scope", on_delete: :cascade
  add_foreign_key "conversation_attachments", "inboxes", column: ["workspace_id", "inbox_id"], primary_key: ["workspace_id", "id"], on_delete: :cascade
  add_foreign_key "conversation_attachments", "messages", column: ["workspace_id", "conversation_id", "message_id"], primary_key: ["workspace_id", "conversation_id", "id"], name: "fk_attachments_message_scope", on_delete: :cascade
  add_foreign_key "conversation_reads", "conversations", column: ["workspace_id", "conversation_id"], primary_key: ["workspace_id", "id"], on_delete: :cascade
  add_foreign_key "conversation_reads", "memberships", column: ["workspace_id", "user_id"], primary_key: ["workspace_id", "user_id"], on_delete: :cascade
  add_foreign_key "conversation_reads", "messages", column: ["conversation_id", "last_read_position"], primary_key: ["conversation_id", "position"]
  add_foreign_key "conversation_tag_links", "conversation_tags", column: ["workspace_id", "conversation_tag_id"], primary_key: ["workspace_id", "id"], on_delete: :cascade
  add_foreign_key "conversation_tag_links", "conversations", column: ["workspace_id", "conversation_id"], primary_key: ["workspace_id", "id"], on_delete: :cascade
  add_foreign_key "conversation_tags", "workspaces", on_delete: :cascade
  add_foreign_key "conversation_timeline_entries", "conversations", column: ["workspace_id", "conversation_id"], primary_key: ["workspace_id", "id"], on_delete: :cascade
  add_foreign_key "conversations", "contacts", column: ["workspace_id", "contact_id"], primary_key: ["workspace_id", "id"]
  add_foreign_key "conversations", "conversations", column: ["workspace_id", "inbox_id", "contact_id", "previous_conversation_id"], primary_key: ["workspace_id", "inbox_id", "contact_id", "id"], name: "fk_conversations_previous_customer_scope"
  add_foreign_key "conversations", "memberships", column: ["workspace_id", "assignee_id"], primary_key: ["workspace_id", "user_id"]
  add_foreign_key "conversations", "teams", column: ["workspace_id", "team_id"], primary_key: ["workspace_id", "id"]
  add_foreign_key "conversations", "visitor_sessions", column: ["workspace_id", "inbox_id", "contact_id", "visitor_session_id"], primary_key: ["workspace_id", "inbox_id", "contact_id", "id"], name: "fk_conversations_origin_customer_scope"
  add_foreign_key "conversations", "visitor_sessions", column: ["workspace_id", "inbox_id", "visitor_session_id"], primary_key: ["workspace_id", "inbox_id", "id"]
  add_foreign_key "customer_email_challenges", "customer_reply_preferences", on_delete: :cascade
  add_foreign_key "customer_reply_accesses", "customer_reply_preferences", on_delete: :cascade
  add_foreign_key "customer_reply_deliveries", "customer_reply_preferences", on_delete: :cascade
  add_foreign_key "customer_reply_deliveries", "outbox_events", on_delete: :cascade
  add_foreign_key "customer_reply_preferences", "conversations", column: ["workspace_id", "inbox_id", "contact_id", "conversation_id"], primary_key: ["workspace_id", "inbox_id", "contact_id", "id"], name: "fk_reply_preferences_conversation_scope", on_delete: :cascade
  add_foreign_key "customer_reply_presences", "conversations", on_delete: :cascade
  add_foreign_key "customer_reply_presences", "customer_reply_sessions", on_delete: :cascade
  add_foreign_key "customer_reply_presences", "visitor_sessions", on_delete: :cascade
  add_foreign_key "customer_reply_sessions", "customer_reply_accesses", on_delete: :cascade
  add_foreign_key "identity_sources", "workspaces"
  add_foreign_key "inboxes", "identity_sources", column: ["workspace_id", "identity_source_id"], primary_key: ["workspace_id", "id"]
  add_foreign_key "inboxes", "teams", column: ["workspace_id", "default_team_id"], primary_key: ["workspace_id", "id"]
  add_foreign_key "inboxes", "workspaces"
  add_foreign_key "memberships", "users"
  add_foreign_key "memberships", "workspaces"
  add_foreign_key "messages", "conversations", column: ["workspace_id", "conversation_id"], primary_key: ["workspace_id", "id"]
  add_foreign_key "messages", "users", column: "sender_user_id"
  add_foreign_key "outbox_events", "conversations", column: ["workspace_id", "conversation_id"], primary_key: ["workspace_id", "id"]
  add_foreign_key "outbox_events", "messages", column: ["workspace_id", "conversation_id", "message_id"], primary_key: ["workspace_id", "conversation_id", "id"]
  add_foreign_key "outbox_events", "workspaces", on_delete: :cascade
  add_foreign_key "saved_replies", "workspaces", on_delete: :cascade
  add_foreign_key "team_memberships", "memberships", column: ["workspace_id", "membership_id"], primary_key: ["workspace_id", "id"], on_delete: :cascade
  add_foreign_key "team_memberships", "teams", column: ["workspace_id", "team_id"], primary_key: ["workspace_id", "id"], on_delete: :cascade
  add_foreign_key "teams", "workspaces"
  add_foreign_key "visitor_sessions", "contacts", column: ["workspace_id", "contact_id"], primary_key: ["workspace_id", "id"]
  add_foreign_key "visitor_sessions", "conversations", column: ["workspace_id", "inbox_id", "contact_id", "current_conversation_id"], primary_key: ["workspace_id", "inbox_id", "contact_id", "id"], name: "fk_visitor_sessions_current_customer_scope"
  add_foreign_key "visitor_sessions", "inboxes", column: ["workspace_id", "inbox_id"], primary_key: ["workspace_id", "id"]
  add_foreign_key "workspace_invitations", "workspaces"
end
