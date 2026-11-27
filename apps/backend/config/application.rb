require_relative "boot"

require "rails"
require "active_model/railtie"
require "active_record/railtie"
require "action_controller/railtie"
require "action_cable/engine"
require "rails/test_unit/railtie"
require_relative "attachment_upload_body_limit"

Bundler.require(*Rails.groups)

module Helpdesk
  class Application < Rails::Application
    config.load_defaults 8.1
    config.api_only = true
    config.generators.system_tests = nil
    config.middleware.insert_before 0, AttachmentUploadBodyLimit
    config.x.attachment_store = nil

    config.filter_parameters += %i[password token secret signing_key authorization body sec_websocket_protocol endpoint
      p256dh auth email code reference search_query file]
    config.action_cable.allowed_request_origins = ENV.fetch("HELPDESK_PUBLIC_ORIGIN", "").split(",").map(&:strip).reject(&:empty?)
  end
end
