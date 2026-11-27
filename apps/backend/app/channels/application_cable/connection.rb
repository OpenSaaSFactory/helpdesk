module ApplicationCable
  class Connection < ActionCable::Connection::Base
    identified_by :helpdesk_session

    SESSION_PROTOCOL = /\Ahelpdesk\.session\.([A-Za-z0-9_-]{43})\z/

    def connect
      # Subscription identifiers are logged by Action Cable during unsubscribe.
      # The offered protocol keeps the credential out of that identifier and the URL.
      protocols = request.get_header("HTTP_SEC_WEBSOCKET_PROTOCOL").to_s.split(/,\s*/)
      tokens = protocols.filter_map { |protocol| protocol[SESSION_PROTOCOL, 1] }
      reject_unauthorized_connection unless tokens.one?

      token = tokens.first
      self.helpdesk_session = AgentSession.authenticate(token) || VisitorSession.authenticate(token)
      reject_unauthorized_connection unless helpdesk_session
    end
  end
end
