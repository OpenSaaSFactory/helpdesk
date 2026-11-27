class PruneConversationAttachmentsJob
  include Sidekiq::Job

  sidekiq_options queue: :outbox, retry: 5

  def perform
    store = AttachmentStore.current
    ConversationAttachment.draft.where(expires_at: ..Time.current).find_each do |draft|
      draft.with_lock do
        next if draft.message_id || draft.expires_at.future?

        store.delete(draft.id)
        draft.destroy!
      end
    rescue ActiveRecord::RecordNotFound
      next
    end

    AttachmentUploadLimit.where(window_start: ...1.hour.ago).delete_all
    store.prune_orphans(ConversationAttachment::DRAFT_TTL.ago)
  end
end
