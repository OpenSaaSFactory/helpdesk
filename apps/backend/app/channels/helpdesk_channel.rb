class HelpdeskChannel < ActionCable::Channel::Base
  WORKSPACE_ID = /\A[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\z/i

  def self.workspace_stream(id)
    "helpdesk:workspace:#{id}"
  end

  def self.visitor_stream(id)
    "helpdesk:visitor:#{id}"
  end

  def subscribed
    stream = authorized_stream
    return reject unless stream

    stream_from(stream, coder: ActiveSupport::JSON) do |event|
      if authorized_stream
        transmit(event)
      else
        stop_all_streams
      end
    end
  end

  private

  def authorized_stream
    case params[:audience]
    when "agent"
      workspace_id = params[:workspace_id]
      return unless workspace_id.is_a?(String) && WORKSPACE_ID.match?(workspace_id)
      return unless active_session?(AgentSession)
      return unless Membership.exists?(workspace_id: workspace_id, user_id: helpdesk_session.user_id)

      self.class.workspace_stream(workspace_id.downcase)
    when "visitor"
      return unless active_session?(VisitorSession)

      self.class.visitor_stream(helpdesk_session.id)
    end
  end

  def active_session?(type)
    helpdesk_session.is_a?(type) &&
      type.where("expires_at > ?", Time.current).exists?(id: helpdesk_session.id)
  end
end
