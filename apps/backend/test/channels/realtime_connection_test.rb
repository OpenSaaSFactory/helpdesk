require "test_helper"

class RealtimeConnectionTest < ActionCable::Connection::TestCase
  tests ApplicationCable::Connection

  test "resolves a visitor credential offered with the Action Cable protocol" do
    workspace = Workspace.create!(name: "Socket support")
    inbox = Inbox.create!(workspace: workspace, name: "Web chat")
    session, token = VisitorSession.issue!(inbox: inbox)

    connect headers: { "Sec-WebSocket-Protocol" => "actioncable-v1-json, helpdesk.session.#{token}" }

    assert_equal session, connection.helpdesk_session
  end

  test "rejects credentials in the connection URL or multiple credential protocols" do
    workspace = Workspace.create!(name: "Socket support")
    inbox = Inbox.create!(workspace: workspace, name: "Web chat")
    _, token = VisitorSession.issue!(inbox: inbox)

    assert_reject_connection { connect params: { token: token } }
    assert_reject_connection do
      connect headers: { "Sec-WebSocket-Protocol" => "actioncable-v1-json, helpdesk.session.#{token}, helpdesk.session.#{token}" }
    end
  end
end
