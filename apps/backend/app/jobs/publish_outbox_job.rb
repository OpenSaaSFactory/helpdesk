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

      conversation = event.conversation
      notification = { type: event.event_type, conversation_id: conversation.id }
      ActionCable.server.broadcast(HelpdeskChannel.workspace_stream(event.workspace_id), notification)
      if conversation.contact&.member?
        ActionCable.server.broadcast(
          HelpdeskChannel.member_stream(conversation.workspace_id, conversation.inbox_id, conversation.contact_id), notification
        )
      elsif conversation.visitor_session_id
        ActionCable.server.broadcast(HelpdeskChannel.visitor_stream(conversation.visitor_session_id), notification)
      end
      event.update!(published_at: Time.current)
      true
    end
  end
end
