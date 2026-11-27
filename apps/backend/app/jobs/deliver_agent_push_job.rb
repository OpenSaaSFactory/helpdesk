class DeliverAgentPushJob
  include Sidekiq::Job

  BATCH_SIZE = 2
  MAX_AGE = 24.hours
  MAX_ATTEMPTS = 6

  sidekiq_options queue: :outbox, retry: false

  def perform
    configuration = AgentWebPush.configuration
    return unless configuration

    AgentPushDelivery.due.order(:next_attempt_at, :id).limit(BATCH_SIZE).pluck(:id, :agent_notification_id).each do |id, notification_id|
      AgentPushDelivery.transaction do
        notification = AgentNotification.find_by(id: notification_id)
        next unless notification

        # Membership removal cascades to delivery rows. Lock the membership
        # first so a concurrent removal can finish without a lock cycle.
        membership = Membership.lock("FOR KEY SHARE").find_by(id: notification.membership_id, workspace_id: notification.workspace_id)
        next unless membership

        delivery = AgentPushDelivery.due.lock("FOR UPDATE SKIP LOCKED").find_by(id: id)
        deliver(delivery, notification, membership, configuration) if delivery
      end
    end
  end

  private

  def deliver(delivery, notification, membership, configuration)
    subscription = AgentPushSubscription.lock.find_by(id: delivery.agent_push_subscription_id)
    expires_at = notification.created_at + MAX_AGE
    ttl = (expires_at - Time.current).floor
    unless ttl.positive? && subscription&.active? && subscription.agent_session.user_id == membership.user_id
      delivery.update!(status: "skipped")
      return
    end

    delivery.attempts += 1
    response = send_push(subscription: subscription, notification: notification, configuration: configuration, ttl: ttl)
    case response
    when Net::HTTPSuccess
      delivery.update!(status: "delivered", sent_at: Time.current)
    when Net::HTTPNotFound, Net::HTTPGone
      subscription.revoke!
      delivery.update!(status: "skipped")
    when Net::HTTPTooManyRequests, Net::HTTPServerError
      retry_later(delivery, expires_at, response["Retry-After"])
    else
      delivery.update!(status: "failed")
    end
  rescue SocketError, Timeout::Error, IOError, SystemCallError, OpenSSL::SSL::SSLError, Net::ProtocolError
    retry_later(delivery, expires_at)
  rescue AgentWebPush::UnsafeEndpoint, OpenSSL::OpenSSLError, ArgumentError
    delivery.update!(status: "failed")
  end

  def send_push(**arguments)
    AgentWebPush.deliver(**arguments)
  end

  def retry_later(delivery, expires_at, retry_after = nil)
    now = Time.current
    backoff = 30.seconds * 2**(delivery.attempts - 1)
    next_attempt = [now + backoff, retry_after_time(retry_after, now)].compact.max
    if delivery.attempts >= MAX_ATTEMPTS || next_attempt >= expires_at
      delivery.update!(status: "failed")
    else
      delivery.update!(next_attempt_at: next_attempt)
    end
  end

  def retry_after_time(value, now)
    return if value.blank?
    return now + value.to_i if /\A[0-9]{1,7}\z/.match?(value)

    Time.httpdate(value)
  rescue ArgumentError
    nil
  end
end
