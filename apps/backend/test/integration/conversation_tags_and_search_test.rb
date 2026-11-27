require "test_helper"

class ConversationTagsAndSearchTest < ActionDispatch::IntegrationTest
  include ActionCable::TestHelper

  setup do
    @workspace = Workspace.create!(name: "Customer support")
    @inbox = @workspace.inboxes.create!(name: "Web chat")
    @outside_workspace = Workspace.create!(name: "Another workspace")
    @outside_inbox = @outside_workspace.inboxes.create!(name: "Another web chat")
    @admin, @admin_headers = create_agent(@workspace, :admin)
    @agent, @agent_headers = create_agent(@workspace, :agent)
    _, @outside_headers = create_agent(@outside_workspace, :admin)
    @base = "/api/v1/workspaces/#{@workspace.id}"
    @tags_path = "#{@base}/tags"
    @search_path = "#{@base}/conversations/search"
  end

  test "only a workspace admin can create rename or archive normalized tags" do
    tag = create_tag("  Cafe\u0301  ")
    assert_equal "Café", tag.fetch("name")

    post @tags_path, headers: @admin_headers, params: { name: "CAFÉ" }, as: :json
    assert_response :conflict
    assert_equal "tag_name_conflict", response.parsed_body.dig("error", "code")
    post @tags_path, headers: @agent_headers, params: { name: "Delivery" }, as: :json
    assert_response :not_found
    post @tags_path, headers: @admin_headers, params: { name: "　 " }, as: :json
    assert_response :unprocessable_content

    get @tags_path, headers: @agent_headers
    assert_response :ok
    assert_equal [tag], response.parsed_body.fetch("tags")
    get @tags_path, headers: @outside_headers
    assert_response :not_found

    conversation = incoming("Invoice update").conversation
    attach(conversation, tag)
    patch "#{@tags_path}/#{tag.fetch('id')}", headers: @agent_headers, params: { name: "배송" }, as: :json
    assert_response :not_found
    patch "#{@tags_path}/#{tag.fetch('id')}", headers: @admin_headers,
      params: { name: "배송", archived: true }, as: :json
    assert_response :ok
    changed = response.parsed_body.fetch("tag")
    assert_equal tag.fetch("id"), changed.fetch("id")
    assert_equal "배송", changed.fetch("name")
    assert changed.fetch("archived")
    assert_equal [conversation.id], search(tag_ids: [tag.fetch("id")]).fetch("conversations").pluck("id")

    attach(conversation, tag)
    attach(incoming("Return update").conversation, tag, expected: :unprocessable_content)
    delete tag_link(conversation, tag), headers: @agent_headers
    assert_response :ok
    assert_empty response.parsed_body.fetch("tags")
  end

  test "attaching and removing a tag is idempotent and broadcasts only to staff" do
    visitor, = VisitorSession.issue!(inbox: @inbox)
    message = CreateVisitorMessage.call(visitor_session: visitor, client_message_id: SecureRandom.uuid, body: "Receipt").message
    conversation = message.conversation
    PublishOutboxJob.new.perform
    workspace_stream = HelpdeskChannel.workspace_stream(@workspace.id)
    visitor_stream = HelpdeskChannel.visitor_stream(visitor.id)

    assert_broadcast_on(workspace_stream, type: "workspace.tags_changed") do
      @tag = create_tag("영수증")
      PublishOutboxJob.new.perform
    end
    before = conversation.reload.attributes
    assert_no_difference ["ConversationRead.count", "AgentNotification.count"] do
      assert_difference ["ConversationTagLink.count", "OutboxEvent.count"], 1 do
        attach(conversation, @tag)
        attach(conversation, @tag, headers: @admin_headers)
      end
      assert_broadcast_on(workspace_stream, type: "conversation.tags_changed", conversation_id: conversation.id) do
        assert_no_broadcasts(visitor_stream) { PublishOutboxJob.new.perform }
      end
      assert_difference "ConversationTagLink.count", -1 do
        assert_difference "OutboxEvent.count", 1 do
          2.times do
            delete tag_link(conversation, @tag), headers: @agent_headers
            assert_response :ok
          end
        end
      end
    end
    assert_equal before, conversation.reload.attributes
  end

  test "search folds Korean and English and anchors the latest matching public message" do
    older = incoming("First refund for 가방")
    conversation = older.conversation
    conversation.contact.update!(name: "김배송")
    newest_match = PersistConversationMessage.call(conversation: conversation, agent: @agent,
      client_message_id: SecureRandom.uuid, body: "REFUND 완료 #{'x' * 120}").message
    PersistConversationMessage.call(conversation: conversation, agent: @agent,
      client_message_id: SecureRandom.uuid, body: "다른 안내")
    conversation.update!(status: :resolved)

    rows = search(search_query: "refUND", status: "resolved").fetch("conversations")
    assert_equal [conversation.id], rows.pluck("id")
    result = rows.sole.fetch("search_match")
    assert_equal newest_match.id, result.fetch("message_id")
    assert_match(/REFUND 완료/, result.fetch("excerpt"))
    assert_operator result.fetch("excerpt").length, :<, newest_match.body.length

    name_rows = search(search_query: "배송".unicode_normalize(:nfd)).fetch("conversations")
    assert_equal [conversation.id], name_rows.pluck("id")
    refute name_rows.sole.key?("search_match")
    body_rows = search(search_query: "가방".unicode_normalize(:nfd)).fetch("conversations")
    assert_equal older.id, body_rows.sole.dig("search_match", "message_id")

    timeline = "#{@base}/conversations/#{conversation.id}/timeline"
    get timeline, params: { around_message: older.id, limit: 1 }, headers: @agent_headers
    assert_response :ok
    assert_equal [older.id], response.parsed_body.fetch("entries").pluck("id")
    assert response.parsed_body.fetch("next_cursor")
    get timeline, params: { around_message: incoming("Elsewhere").id }, headers: @agent_headers
    assert_response :not_found
    get timeline, params: { around_message: older.id, around: older.id }, headers: @agent_headers
    assert_response :unprocessable_content
  end

  test "tag intersection and operating filters apply before pagination with a scoped cursor" do
    delivery = create_tag("배송")
    refund = create_tag("환불")
    both_tag_ids = [delivery, refund].pluck("id")
    earlier = incoming("배송 확인").conversation
    later = incoming("배송 재확인").conversation
    resolved = incoming("배송 완료").conversation
    resolved.update!(status: :resolved, assignee: @agent)
    one_tag = incoming("배송 사고").conversation
    [earlier, later, one_tag, resolved].each { |conversation| attach(conversation, delivery) }
    [earlier, later, resolved].each { |conversation| attach(conversation, refund) }

    filters = { search_query: "배송", tag_ids: both_tag_ids, view: "unassigned", status: "open", unread: true }
    first_page = search(**filters, limit: 1)
    assert_equal [later.id], first_page.fetch("conversations").pluck("id")
    assert_equal 2, first_page.fetch("unread_conversation_count")
    cursor = first_page.fetch("next_cursor")
    refute_includes Base64.decode64(cursor.split("--").first), "배송".b
    second_page = search(**filters.merge(tag_ids: both_tag_ids.reverse), cursor: cursor, limit: 1)
    assert_equal [earlier.id], second_page.fetch("conversations").pluck("id")
    assert_nil second_page.fetch("next_cursor")

    [filters.merge(search_query: "확인"), filters.merge(tag_ids: both_tag_ids.first(1)), filters.merge(unread: false)].each do |changed|
      search(**changed, cursor: cursor, limit: 1, expected: :unprocessable_content)
    end
    search(**filters, cursor: cursor, limit: 1, expected: :unprocessable_content, headers: @admin_headers)
  end

  test "search refuses foreign tags and never returns other customers, internal notes or wildcard matches" do
    outside_tag = create_tag("분리", workspace: @outside_workspace, headers: @outside_headers)
    outside = incoming("confidential overseas", inbox: @outside_inbox).conversation
    outside.contact.update!(name: "Private customer")
    visible_message = incoming("Actual public 100%_ok inside")
    visible = visible_message.conversation
    incoming("Actual public 100AAok inside")
    post "#{@base}/conversations/#{visible.id}/notes", headers: @admin_headers,
      params: { client_request_id: SecureRandom.uuid, body: "private memo keywords" }, as: :json
    assert_response :created
    attach(visible, outside_tag, expected: :not_found)
    search(tag_ids: [outside_tag.fetch("id")], expected: :unprocessable_content)

    ["confidential", "Private customer", "private memo"].each do |term|
      result = search(search_query: term)
      assert_empty result.fetch("conversations")
      assert_equal 0, result.fetch("unread_conversation_count")
    end
    literal = search(search_query: "%_").fetch("conversations")
    assert_equal [visible.id], literal.pluck("id")
    search(search_query: "가", expected: :unprocessable_content)
    search(search_query: "가" * 121, expected: :unprocessable_content)
    search(search_query: "public", expected: :not_found, headers: @outside_headers)
  end

  private

  def create_agent(workspace, role)
    user = User.create!(email: "#{SecureRandom.hex(3)}@example.test", password: "test-password")
    Membership.create!(workspace: workspace, user: user, role: role)
    _, token = AgentSession.issue!(user: user)
    [user, { "Authorization" => "Bearer #{token}" }]
  end

  def create_tag(name, workspace: @workspace, headers: @admin_headers)
    post "/api/v1/workspaces/#{workspace.id}/tags", headers: headers, params: { name: name }, as: :json
    assert_response :created
    response.parsed_body.fetch("tag")
  end

  def tag_link(conversation, tag)
    "#{@base}/conversations/#{conversation.id}/tags/#{tag.fetch('id')}"
  end

  def attach(conversation, tag, expected: :ok, headers: @agent_headers)
    put tag_link(conversation, tag), headers: headers
    assert_response expected
  end

  def incoming(body, inbox: @inbox)
    visitor, = VisitorSession.issue!(inbox: inbox)
    CreateVisitorMessage.call(visitor_session: visitor, client_message_id: SecureRandom.uuid, body: body).message
  end

  def search(limit: 30, expected: :ok, headers: @agent_headers, **params)
    post "#{@search_path}?limit=#{limit}", headers: headers, params: params, as: :json
    assert_response expected
    response.parsed_body
  end
end
