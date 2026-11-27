redis_options = { url: ENV.fetch("REDIS_URL", "redis://127.0.0.1:6379/0") }

Sidekiq.configure_client do |config|
  config.redis = redis_options
end

Sidekiq.configure_server do |config|
  config.redis = redis_options
  poller = nil

  config.on(:startup) do
    poller = OutboxPoller.new
    poller.start
  end

  config.on(:quiet) { poller&.stop }
  config.on(:shutdown) { poller&.stop }
end
