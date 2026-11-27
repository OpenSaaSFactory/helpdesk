module Api
  module V1
    class AgentNotificationsController < BaseController
      def index
        scope = notifications
        records, next_cursor = page(scope, direction: :desc)
        render json: {
          notifications: records.map { |record| notification_json(record) },
          next_cursor: next_cursor, unread_count: scope.unread.count
        }
      end

      def show
        render json: { notification: notification_json(notifications.find(path_id!(:notification_id))) }
      end

      def update
        record = AgentNotification.transaction do
          membership = current_membership(lock: true)
          notification = notifications(membership).lock.find(path_id!(:notification_id))
          if !notification.read_at
            notification.update!(read_at: Time.current)
            OutboxEvent.record!(
              conversation: notification.conversation, type: "notification.changed", payload: { user_id: membership.user_id }
            )
          end
          notification
        end
        render json: { notification: notification_json(record) }
      end

      private

      def current_membership(lock: false)
        session = AgentSession.authenticate(bearer_token) || raise(Unauthorized)
        scope = Membership.where(workspace_id: path_id!(:workspace_id), user_id: session.user_id)
        scope = scope.lock("FOR KEY SHARE") if lock
        scope.first!
      end

      def notifications(membership = current_membership)
        AgentNotification.where(workspace_id: membership.workspace_id, membership_id: membership.id)
      end

      def notification_json(record)
        data = {
          id: record.id, conversation_id: record.conversation_id, type: record.kind,
          created_at: record.created_at.iso8601(6), read_at: record.read_at&.iso8601(6)
        }
        data[:timeline_entry_id] = record.timeline_entry_id if record.timeline_entry_id
        data
      end
    end
  end
end
