class PublishOutboxJob
  include Sidekiq::Job

  BATCH_SIZE = 100

  sidekiq_options queue: :outbox, retry: false

  def perform
    BATCH_SIZE.times do
      break unless publish_next
    end
  end

  private

  def publish_next
    OutboxEvent.transaction do
      event = OutboxEvent.where(published_at: nil).order(:created_at, :id).lock("FOR UPDATE SKIP LOCKED").first
      next false unless event

      publish(event)
      event.update!(published_at: Time.current)
      true
    end
  end

  def publish(event)
    case event.event_type
    when /\Aworkspace\./
      ActionCable.server.broadcast(HelpdeskChannel.workspace_stream(event.workspace_id), { type: event.event_type })
    when "conversation.read_changed"
      broadcast_personal(event.workspace_id, event.payload.fetch("user_id"),
        type: event.event_type, conversation_id: event.conversation_id)
    when "notification.changed"
      broadcast_personal(event.workspace_id, event.payload.fetch("user_id"), type: event.event_type)
    when "conversation.timeline_changed"
      broadcast_workspace(event)
      publish_agent_notifications(event)
    else
      publish_conversation_change(event)
      publish_agent_notifications(event)
    end
  end

  def publish_agent_notifications(event)
    notifications = event.agent_notifications.eager_load(:membership).to_a
    return if notifications.empty?

    AgentPushDelivery.schedule!(notifications) if AgentWebPush.configuration
    notifications.each do |notification|
      broadcast_personal(event.workspace_id, notification.membership.user_id, type: "notification.changed")
    end
  end

  def broadcast_personal(workspace_id, user_id, payload)
    ActionCable.server.broadcast(HelpdeskChannel.agent_notifications_stream(workspace_id, user_id), payload)
  end

  def broadcast_workspace(event)
    payload = { type: event.event_type, conversation_id: event.conversation_id }
    ActionCable.server.broadcast(HelpdeskChannel.workspace_stream(event.workspace_id), payload)
    payload
  end

  def publish_conversation_change(event)
    payload = broadcast_workspace(event)
    return if event.payload["agent_only"] == true

    conversation = event.conversation
    if conversation.contact&.member?
      ActionCable.server.broadcast(
        HelpdeskChannel.member_stream(conversation.workspace_id, conversation.inbox_id, conversation.contact_id), payload
      )
    elsif conversation.visitor_session_id
      ActionCable.server.broadcast(HelpdeskChannel.visitor_stream(conversation.visitor_session_id), payload)
    end
  end
end
