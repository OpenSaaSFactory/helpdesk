module Api
  module V1
    class TeamRoutingController < BaseController
      wrap_parameters false
      rescue_from BusinessHours::InvalidSchedule, with: :render_invalid_request

      def index
        member = membership!
        workspace = member.workspace_id
        teams = Team.where(workspace_id: workspace).includes(team_memberships: :membership).order(:name, :id)
        result = { teams: teams.map { |team| team_json(team) } }
        if member.admin?
          result[:capacities] = Membership.where(workspace_id: workspace).order(:user_id).pluck(:user_id, :routing_capacity)
            .map { |user_id, capacity| { user_id: user_id, capacity: capacity } }
        end
        render json: result
      end

      def create
        team = with_admin do |admin|
          values = json_parameters
          team = Team.new(workspace_id: admin.workspace_id)
          update_team!(team, admin, values)
        end
        render json: { team: team_json(team) }, status: :created
      end

      def update
        team = with_admin do |admin|
          team = Team.active.find_by!(workspace_id: admin.workspace_id, id: path_id!(:team_id))
          values = json_parameters
          if values.key?("archived")
            unless values["archived"] == true && values.keys == ["archived"]
              raise InvalidRequest, "Archive is a separate operation."
            end
            archive!(team)
          else
            update_team!(team, admin, values)
          end
        end
        render json: { team: team_json(team) }
      end

      def inbox
        result = with_admin do |admin|
          inbox = Inbox.find_by!(workspace_id: admin.workspace_id, id: path_id!(:inbox_id))
          values = json_parameters
          unless values.keys.intersect?(%w[default_team_id business_hours])
            raise InvalidRequest, "Provide default_team_id or business_hours."
          end

          if values.key?("default_team_id")
            team_id = values["default_team_id"]
            unless team_id.nil? || (ConversationRouting.uuid?(team_id) && Team.active.exists?(id: team_id, workspace_id: admin.workspace_id))
              raise InvalidRequest, "default_team_id must identify an active team in this workspace."
            end
            inbox.default_team_id = team_id
          end
          if values.key?("business_hours")
            hours = values["business_hours"]
            raise InvalidRequest, "Provide an object for business_hours." unless hours.is_a?(Hash)

            enabled, timezone, schedule = hours.values_at("enabled", "timezone", "schedule")
            schedule = BusinessHours.validate!(enabled: enabled, timezone: timezone, schedule: schedule)
            inbox.assign_attributes(business_hours_enabled: enabled, business_hours_timezone: timezone, business_hours_schedule: schedule)
          end
          inbox.save!
          invalidate_workspace(admin.workspace_id) if inbox.saved_changes?
          inbox.routing_json
        end
        render json: { routing: result }
      end

      def capacity
        with_admin do |admin|
          capacity = json_field("capacity")
          unless capacity.is_a?(Integer) && capacity.between?(0, 100)
            raise InvalidRequest, "Capacity must be an integer from 0 through 100."
          end

          member = Membership.find_by!(workspace_id: admin.workspace_id, user_id: path_id!(:user_id))
          member.update!(routing_capacity: capacity)
          invalidate_workspace(admin.workspace_id) if member.saved_changes?
        end
        head :no_content
      end

      private

      def membership!
        session = AgentSession.authenticate(bearer_token) || raise(Unauthorized)
        Membership.find_by!(workspace_id: path_id!(:workspace_id), user_id: session.user_id)
      end

      def with_admin
        membership = membership!
        raise ActiveRecord::RecordNotFound unless membership.admin?

        ConversationRouting.synchronize(membership.workspace_id) do
          locked = Membership.where(id: membership.id, role: :admin).lock("FOR KEY SHARE").first!
          yield locked
        end
      end

      def update_team!(team, actor, values)
        if team.new_record? || values.key?("name")
          name = values["name"]
          unless name.is_a?(String) && name.valid_encoding? && !name.include?("\0") && name.strip.present? && name.strip.length <= 120
            raise InvalidRequest, "Provide a team name of up to 120 characters."
          end
          team.name = name.strip.unicode_normalize(:nfc)
          if Team.active.where(workspace_id: team.workspace_id).where.not(id: team.id).exists?(["lower(name) = lower(?)", team.name])
            raise InvalidRequest, "A team already uses this name."
          end
        end
        if values.key?("auto_assign")
          auto_assign = values["auto_assign"]
          raise InvalidRequest, "auto_assign must be true or false." unless [true, false].include?(auto_assign)

          team.auto_assign = auto_assign
        end

        team.save!
        replace_members!(team, actor.user, values["members"]) if values.key?("members")
        invalidate_workspace(team.workspace_id) if team.saved_changes? || values.key?("members")
        team
      end

      def replace_members!(team, actor, requested)
        unless requested.is_a?(Array) && requested.all? { |value| value.is_a?(Hash) && ConversationRouting.uuid?(value["user_id"]) && [true, false].include?(value["auto_assign"]) }
          raise InvalidRequest, "Provide each team member's user_id and auto_assign setting."
        end

        user_ids = requested.map { |value| value.fetch("user_id").downcase }
        members = Membership.where(workspace_id: team.workspace_id, user_id: user_ids).order(:id).lock("FOR KEY SHARE").index_by(&:user_id)
        unless members.size == user_ids.size
          raise InvalidRequest, "Team members must be distinct users in this workspace."
        end

        removed = team.team_memberships.includes(:membership).where.not(membership_id: members.values.map(&:id))
        removed_user_ids = removed.map { |entry| entry.membership.user_id }
        removed.delete_all
        requested.each do |value|
          membership = members.fetch(value.fetch("user_id").downcase)
          entry = team.team_memberships.find_or_initialize_by(membership_id: membership.id, workspace_id: team.workspace_id)
          entry.update!(auto_assign: value.fetch("auto_assign"))
        end
        Conversation.where(workspace_id: team.workspace_id, team_id: team.id, status: :open, assignee_id: removed_user_ids)
          .order(:id).lock.each do |conversation|
          conversation.update!(assignee_id: nil, team_entered_at: Time.current)
          kind = "conversation_routed" unless conversation.snoozed_until
          ConversationRouting.record_change!(conversation, actor: actor, kind: kind)
        end
      end

      def archive!(team)
        if Inbox.exists?(workspace_id: team.workspace_id, default_team_id: team.id) ||
            Conversation.exists?(workspace_id: team.workspace_id, team_id: team.id, status: :open)
          raise InvalidRequest, "Move open and snoozed conversations and change default inbox teams before archiving."
        end

        team.update!(archived_at: Time.current)
        invalidate_workspace(team.workspace_id)
        team
      end

      def invalidate_workspace(workspace_id)
        OutboxEvent.record_workspace!(workspace_id: workspace_id, type: "workspace.routing_changed")
      end

      def team_json(team)
        {
          id: team.id, name: team.name, auto_assign: team.auto_assign?, archived_at: team.archived_at&.iso8601(6),
          members: team.team_memberships.map { |entry| { user_id: entry.membership.user_id, auto_assign: entry.auto_assign? } }
            .sort_by { |entry| entry[:user_id] }
        }
      end
    end
  end
end
