class OutboxPoller
  INTERVAL = 1

  def initialize
    @stop = Queue.new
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
    end
  rescue StandardError => error
    Rails.logger.error("Outbox poll failed (#{error.class})")
  end
end
