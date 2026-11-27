require "test_helper"

class TeamRoutingTest < ActionDispatch::IntegrationTest
  setup do
    @workspace = Workspace.create!(name: "Support")
    @inbox = Inbox.create!(workspace: @workspace, name: "Main")
    @admin, @admin_token = agent(@workspace, "admin", :admin)
    @first, @first_token = agent(@workspace, "first")
    @second, @second_token = agent(@workspace, "second")
    @third, @third_token = agent(@workspace, "third")
    @foreign_workspace = Workspace.create!(name: "External")
    @foreign, @foreign_token = agent(@foreign_workspace, "external", :admin)
    @base = "/api/v1/workspaces/#{@workspace.id}"
    @visitor_path = "/api/v1/visitor/conversation/messages"
  end

  test "default team routes the first public message once and team queue composes with status and ownership" do
    team = create_team("Delivery", @first, @second)
    other_team = create_team("Billing", @third)
    configure(default_team_id: team)
    standalone = Inbox.create!(workspace: @workspace, name: "General")
    visitor = VisitorSession.issue!(inbox: @inbox).last
    requested_id = SecureRandom.uuid
    conversation = send_customer_message(visitor, "Tracking number", client_id: requested_id)
    assert_equal team, conversation.team_id
    assert_nil conversation.assignee_id
    assert_equal [@first.id, @second.id].sort,
      AgentNotification.where(conversation:, kind: "conversation_started").includes(:membership).map { |notification| notification.membership.user_id }.sort
    assert_no_difference ["Conversation.count", "Message.count", "AgentNotification.count"] do
      send_customer_message(visitor, "Tracking number", client_id: requested_id, status: :ok)
    end
    general = send_customer_message(VisitorSession.issue!(inbox: standalone).last, "General request")
    assert_nil general.team_id
    assert_equal [conversation.id], queue(team_id: team, status: "open", view: "unassigned")
    assert_equal [general.id], queue(team_id: "none", status: "open", view: "unassigned")

    update_conversation(conversation, { assignee_id: @third.id }, status: 422)
    update_conversation(conversation, { assignee_id: @first.id })
    assert_equal [], queue(team_id: team, status: "open", view: "unassigned")
    update_conversation(conversation, { team_id: other_team, assignee_id: @first.id }, status: 422)
    update_conversation(conversation, { team_id: other_team })
    assert_nil conversation.reload.assignee_id
    assert_equal [conversation.id], queue(team_id: other_team, status: "open", view: "unassigned")
    assert_equal [@third.id], AgentNotification.where(conversation:, kind: "conversation_routed").includes(:membership)
      .map { |notification| notification.membership.user_id }
    assert_equal [], queue(team_id: team, status: "open", view: "unassigned")
    assert_equal 2, conversation.timeline_entries.where(kind: "assignment_changed").count
    assert_nil conversation.reload.snoozed_until
  end

  test "admin team membership changes release only open assignees, filter archived history, and protect workspace boundaries" do
    team = create_team("Delivery", @first, @second)
    configure(default_team_id: team)
    one_token = VisitorSession.issue!(inbox: @inbox).last
    one = send_customer_message(one_token, "Order parcel")
    two = send_customer_message(VisitorSession.issue!(inbox: @inbox).last, "Refund parcel")
    three = send_customer_message(VisitorSession.issue!(inbox: @inbox).last, "Completed parcel")
    [one, two, three].each { |conversation| update_conversation(conversation, { assignee_id: @first.id }) }
    update_conversation(two, { snoozed_until: 1.hour.from_now.iso8601 })
    update_conversation(three, { status: "resolved" })
    scheduled = two.reload.snooze_reservation_id
    patch "#{@base}/teams/#{team}", params: { members: roster(@second) }, headers: auth(@first_token), as: :json
    assert_response :not_found
    patch "#{@base}/teams/#{team}", params: { members: roster(@second, @foreign) }, headers: auth(@admin_token), as: :json
    assert_response 422
    assert_equal @first.id, one.reload.assignee_id
    patch "#{@base}/teams/#{team}", params: { members: roster(@second) }, headers: auth(@admin_token), as: :json
    assert_response :ok
    assert_nil one.reload.assignee_id
    assert_nil two.reload.assignee_id
    assert_equal scheduled, two.snooze_reservation_id
    assert_equal @first.id, three.reload.assignee_id
    assert_equal [one.id], queue(team_id: team, status: "open", view: "unassigned")
    assert_equal [two.id], queue(team_id: team, status: "snoozed", view: "unassigned")
    get "#{@base}/teams", headers: auth(@foreign_token)
    assert_response :not_found
    get "#{@base}/teams", headers: auth(@first_token)
    assert_response :ok
    refute response.parsed_body.key?("capacities")
    patch "#{@base}/teams/#{team}", params: { archived: true }, headers: auth(@admin_token), as: :json
    assert_response 422
    configure(default_team_id: nil)
    update_conversation(one, { status: "resolved" })
    update_conversation(two, { status: "resolved" })
    patch "#{@base}/teams/#{team}", params: { archived: true }, headers: auth(@admin_token), as: :json
    assert_response :ok
    assert_equal [one.id, two.id, three.id].sort, queue(team_id: team, status: "resolved").sort
    send_customer_message(one_token, "Returned after team archived")
    assert_nil one.reload.team_id
    assert_nil one.assignee_id
    assert_equal [one.id], queue(team_id: "none", status: "open")
  end

  test "snooze remains an internal state and concurrent expiration cannot overwrite a newer reservation or public send" do
    started = Time.current.change(usec: 0)
    travel_to(started)
    team = create_team("Delivery", @first, @second)
    configure(default_team_id: team)
    visitor = VisitorSession.issue!(inbox: @inbox).last
    conversation = send_customer_message(visitor, "Where is it?")
    update_conversation(conversation, { assignee_id: @first.id, snoozed_until: 5.minutes.from_now.iso8601 })
    old_reservation = conversation.reload.snooze_reservation_id
    update_conversation(conversation, { snoozed_until: 8.minutes.from_now.iso8601 })
    assert_not_equal old_reservation, conversation.reload.snooze_reservation_id
    assert_equal [conversation.id], queue(status: "snoozed")
    assert_empty queue(status: "open")
    get @visitor_path, headers: auth(visitor)
    assert_response :ok
    assert_equal "Where is it?", response.parsed_body.fetch("messages").sole.fetch("body")
    refute response.parsed_body.key?("snoozed_until")

    travel_to(started + 6.minutes)
    ConversationRouting.clear_due!(workspace_id: @workspace.id, conversation_id: conversation.id, reservation_id: old_reservation)
    EvaluateConversationRoutingJob.new.perform
    assert conversation.reload.snoozed_until
    travel_to(started + 9.minutes)
    assert_difference "AgentNotification.where(kind: 'conversation_unsnoozed').count", 1 do
      2.times { EvaluateConversationRoutingJob.new.perform }
    end
    assert_nil conversation.reload.snoozed_until
    notice = AgentNotification.find_by!(conversation:, kind: "conversation_unsnoozed")
    assert_equal @first.id, notice.membership.user_id
    assert_equal true, notice.outbox_event.payload["agent_only"]

    update_conversation(conversation, { snoozed_until: 5.minutes.from_now.iso8601 })
    reserved = conversation.reload.snooze_reservation_id
    travel(6.minutes)
    send_customer_message(visitor, "Another question")
    ConversationRouting.clear_due!(workspace_id: @workspace.id, conversation_id: conversation.id, reservation_id: reserved)
    assert_nil conversation.reload.snooze_reservation_id
    assert_equal [conversation.id], queue(status: "open")
    assert_equal 1, AgentNotification.where(conversation:, kind: "conversation_unsnoozed").count

    update_conversation(conversation, { snoozed_until: 1.minute.from_now.iso8601 })
    update_conversation(conversation, { status: "resolved" })
    assert_nil conversation.reload.snoozed_until
    update_conversation(conversation, { snoozed_until: 1.minute.from_now.iso8601 }, status: 422)
  end

  test "operating hours are calculated in inbox time zone for gaps and duplicated wall times" do
    closed = { enabled: true, timezone: "America/New_York", schedule: { sun: [{ start: "02:30", end: "04:00" }] } }
    configure(business_hours: closed)
    travel_to Time.utc(2026, 3, 8, 6, 59) do
      visitor = VisitorSession.issue!(inbox: @inbox).last
      get @visitor_path, headers: auth(visitor)
      assert_response :ok
      state = response.parsed_body.fetch("operating_hours")
      assert_equal false, state.fetch("open")
      assert_equal Time.utc(2026, 3, 8, 7), Time.iso8601(state.fetch("next_open_at"))
      conversation = send_customer_message(visitor, "Outside opening hours")
      assert_equal false, response.parsed_body.dig("operating_hours", "open")
      assert_equal 1, conversation.messages.count
      post "#{@base}/conversations/#{conversation.id}/messages", params: { client_message_id: SecureRandom.uuid, body: "Actual reply" },
        headers: auth(@first_token), as: :json
      assert_response :created
      assert_equal 2, conversation.messages.count
    end
    assert BusinessHours.new(@inbox.reload).open_at?(Time.utc(2026, 3, 8, 7))
    refute BusinessHours.new(@inbox).open_at?(Time.utc(2026, 3, 8, 8))

    configure(business_hours: { enabled: true, timezone: "America/New_York", schedule: { sun: [{ start: "01:15", end: "01:40" }] } })
    hours = BusinessHours.new(@inbox.reload)
    assert hours.open_at?(Time.utc(2026, 11, 1, 5, 15))
    assert hours.open_at?(Time.utc(2026, 11, 1, 6, 15))
    refute hours.open_at?(Time.utc(2026, 11, 1, 6, 40))
    assert_equal Time.utc(2026, 11, 1, 6, 15), Time.iso8601(hours.status_at(Time.utc(2026, 11, 1, 5, 50)).fetch(:next_open_at))
    configure(business_hours: { enabled: true, timezone: "America/New_York", schedule: { mon: [
      { start: "08:00", end: "12:00" }, { start: "11:00", end: "15:00" }
    ] } }, status: 422)
    assert @inbox.reload.business_hours_enabled?
    assert_equal 1, @inbox.business_hours_schedule.fetch("sun").size
  end

  test "automatic routing respects operating hours, workspace capacity, FIFO, and stored manual choices" do
    travel_to Time.utc(2026, 11, 30, 7, 0) do
      @admin_token = AgentSession.issue!(user: @admin).last
      team = create_team("Delivery", @first, @second, auto_assign: true)
      configure(default_team_id: team, business_hours: { enabled: true, timezone: "UTC", schedule: { mon: [{ start: "08:00", end: "18:00" }] } })
      set_capacity(@first, 1)
      set_capacity(@second, 1)
      general = Inbox.create!(workspace: @workspace, name: "General")
      occupied = send_customer_message(VisitorSession.issue!(inbox: general).last, "Already handling elsewhere")
      update_conversation(occupied, { assignee_id: @first.id })
      first = send_customer_message(VisitorSession.issue!(inbox: @inbox).last, "Oldest")
      travel 1.minute
      second = send_customer_message(VisitorSession.issue!(inbox: @inbox).last, "Next")
      travel 1.minute
      manual = send_customer_message(VisitorSession.issue!(inbox: @inbox).last, "Manually taken")
      update_conversation(manual, { assignee_id: @second.id })
      EvaluateConversationRoutingJob.new.perform
      assert_nil first.reload.assignee_id
      assert_nil second.reload.assignee_id
      travel_to Time.utc(2026, 11, 30, 8, 0)
      EvaluateConversationRoutingJob.new.perform
      assert_nil first.reload.assignee_id
      assert_nil second.reload.assignee_id

      update_conversation(manual, { status: "resolved" })
      assert_difference "AgentNotification.where(kind: 'conversation_assigned').count", 1 do
        2.times { EvaluateConversationRoutingJob.new.perform }
      end
      assert_equal @second.id, first.reload.assignee_id
      assert_nil second.reload.assignee_id
      assert_equal @second.id, manual.reload.assignee_id
      assert_nil first.timeline_entries.last.author_user_id
      update_conversation(occupied, { status: "resolved" })
      EvaluateConversationRoutingJob.new.perform
      assert_equal @first.id, second.reload.assignee_id
    end
  end

  private

  def agent(workspace, prefix, role = :agent)
    user = User.create!(email: "#{prefix}@example.test", password: "long-test-password")
    Membership.create!(workspace: workspace, user: user, role: role)
    [user, AgentSession.issue!(user: user).last]
  end

  def auth(token)
    { "Authorization" => "Bearer #{token}" }
  end

  def roster(*users)
    users.map { |user| { user_id: user.id, auto_assign: true } }
  end

  def create_team(name, *users, auto_assign: false)
    post "#{@base}/teams", params: { name: name, auto_assign: auto_assign, members: roster(*users) }, headers: auth(@admin_token), as: :json
    assert_response :created
    response.parsed_body.fetch("team").fetch("id")
  end

  def update_conversation(conversation, values, status: :ok)
    patch "#{@base}/conversations/#{conversation.id}", params: values, headers: auth(@admin_token), as: :json
    assert_response status
  end

  def set_capacity(member, value)
    patch "#{@base}/routing_capacity/#{member.id}", params: { capacity: value }, headers: auth(@admin_token), as: :json
    assert_response :no_content
  end

  def configure(status: :ok, **values)
    patch "#{@base}/inboxes/#{@inbox.id}/routing", params: values, headers: auth(@admin_token), as: :json
    assert_response status
  end

  def send_customer_message(token, body, client_id: SecureRandom.uuid, status: :created)
    post @visitor_path, params: { client_message_id: client_id, body: body }, headers: auth(token), as: :json
    assert_response status
    Conversation.find(response.parsed_body.fetch("message").fetch("conversation_id"))
  end

  def queue(token: @admin_token, **values)
    get "#{@base}/conversations", params: values, headers: auth(token)
    assert_response :ok
    response.parsed_body.fetch("conversations").pluck("id")
  end
end
