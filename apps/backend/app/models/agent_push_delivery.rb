class AgentPushDelivery < ApplicationRecord
  belongs_to :agent_notification
  belongs_to :agent_push_subscription

  scope :due, -> { where(status: "pending").where(next_attempt_at: ..Time.current) }

  def self.schedule!(notifications)
    recipients = notifications.group_by { |notification| notification.membership.user_id }
    return if recipients.empty?

    subscriptions = AgentPushSubscription.active.joins(:agent_session).where(agent_sessions: { user_id: recipients.keys })
    now = Time.current
    deliveries = subscriptions.pluck("agent_sessions.user_id", "agent_push_subscriptions.id").flat_map do |user_id, subscription_id|
      recipients.fetch(user_id).map do |notification|
        { agent_notification_id: notification.id, agent_push_subscription_id: subscription_id, next_attempt_at: now }
      end
    end
    insert_all(deliveries, unique_by: :index_agent_push_deliveries_identity) if deliveries.any?
  end
end
