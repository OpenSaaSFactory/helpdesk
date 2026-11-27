module Api
  module V1
    class ConversationTagsController < BaseController
      rescue_from ActiveRecord::RecordNotUnique, with: :duplicate_name

      def index
        membership = membership_scope.first!
        tags = tag_scope(membership).order(:normalized_name, :id)
        render json: { tags: tags.map(&:as_tag_json) }
      end

      def create
        tag = ApplicationRecord.transaction do
          membership = membership_scope.where(role: :admin).lock("FOR SHARE").first!
          attributes = name_attributes!(json_field("name"))
          tag_scope(membership).create!(attributes).tap { publish_catalog_change(membership) }
        end
        render json: { tag: tag.as_tag_json }, status: :created
      end

      def update
        tag = ApplicationRecord.transaction do
          membership = membership_scope.where(role: :admin).lock("FOR SHARE").first!
          tag = tag_scope(membership).lock.find(path_id!(:tag_id))
          values = json_parameters
          unless values.key?("name") || values["archived"] == true
            raise InvalidRequest, "Provide a tag name or request archival."
          end
          if values.key?("archived") && values["archived"] != true
            raise InvalidRequest, "archived must be true."
          end

          tag.assign_attributes(name_attributes!(values["name"])) if values.key?("name")
          tag.archived_at ||= Time.current if values["archived"] == true
          if tag.changed?
            tag.save!
            publish_catalog_change(membership)
          end
          tag
        end
        render json: { tag: tag.as_tag_json }
      end

      def attach
        change_link(attach: true)
      end

      def detach
        change_link(attach: false)
      end

      private

      def change_link(attach:)
        tags = ApplicationRecord.transaction do
          membership = membership_scope.lock("FOR KEY SHARE").first!
          conversation = Conversation.where(workspace_id: membership.workspace_id).lock.find(path_id!(:conversation_id))
          tag = tag_scope(membership).lock("FOR SHARE").find(path_id!(:tag_id))
          links = conversation.conversation_tag_links.where(workspace_id: membership.workspace_id, conversation_tag_id: tag.id)
          if attach
            unless links.exists?
              raise InvalidRequest, "Archived tags cannot be attached." if tag.archived_at

              links.create!
              publish_conversation_change(conversation)
            end
          elsif links.delete_all.positive?
            publish_conversation_change(conversation)
          end
          conversation.conversation_tags.order(:normalized_name, :id).map(&:as_tag_json)
        end
        render json: { tags: tags }
      end

      def name_attributes!(value)
        ConversationTag.name_attributes(value) || raise(InvalidRequest, "Enter a tag name of up to 64 characters.")
      end

      def membership_scope
        session = AgentSession.authenticate(bearer_token) || raise(Unauthorized)
        Membership.where(workspace_id: path_id!(:workspace_id), user_id: session.user_id)
      end

      def tag_scope(membership)
        ConversationTag.where(workspace_id: membership.workspace_id)
      end

      def publish_catalog_change(membership)
        OutboxEvent.record_workspace!(workspace_id: membership.workspace_id, type: "workspace.tags_changed")
      end

      def publish_conversation_change(conversation)
        OutboxEvent.record!(conversation: conversation, type: "conversation.tags_changed", payload: { agent_only: true })
      end

      def duplicate_name
        render_error(:conflict, "tag_name_conflict", "This workspace already contains a tag with that name.")
      end
    end
  end
end
