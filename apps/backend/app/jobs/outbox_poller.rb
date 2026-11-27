class OutboxPoller
  INTERVAL = 1

  def initialize
    @stop = Queue.new
    @last_presence_prune = nil
  end

  def start
    @thread = Thread.new do
      loop do
        enqueue_pending
        break if @stop.pop(timeout: INTERVAL)
      end
    end
  end

  def stop
    @stop << true
    @thread&.join(5)
  end

  private

  def enqueue_pending
    Rails.application.executor.wrap do
      PublishOutboxJob.perform_async if OutboxEvent.exists?(published_at: nil)
      DeliverAgentPushJob.perform_async if AgentWebPush.configuration && AgentPushDelivery.due.exists?
      DeliverCustomerEmailChallengesJob.perform_async if CustomerEmailChallenge.work_pending.exists?
      DeliverCustomerReplyJob.perform_async if CustomerReplyDelivery.work_due?
      prune_reply_presence
    end
  rescue StandardError => error
    Rails.logger.error("Outbox poll failed (#{error.class})")
  end

  def prune_reply_presence
    return if @last_presence_prune && @last_presence_prune > 1.hour.ago

    CustomerReplyPresence.prune
    @last_presence_prune = Time.current
  end
end
