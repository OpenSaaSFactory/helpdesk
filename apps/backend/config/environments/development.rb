Rails.application.configure do
  config.hosts << "backend" if ENV["HELPDESK_CONNECTOR_URL"].present?
  config.enable_reloading = true
  config.eager_load = false
  config.consider_all_requests_local = true
  config.active_record.migration_error = :page_load
end
