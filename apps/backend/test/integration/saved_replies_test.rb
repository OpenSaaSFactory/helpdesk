require "test_helper"

class SavedRepliesTest < ActionDispatch::IntegrationTest
  setup do
    @workspace = Workspace.create!(name: "Delivery")
    @other_workspace = Workspace.create!(name: "Separate team")
    @admin, @admin_headers = sign_in(@workspace, :admin)
    @agent, @agent_headers = sign_in(@workspace, :agent)
    _, @outside_headers = sign_in(@other_workspace, :admin)
    @path = "/api/v1/workspaces/#{@workspace.id}/saved_replies"
    @other_path = "/api/v1/workspaces/#{@other_workspace.id}/saved_replies"
  end

  test "administrators manage isolated saved replies while current agents can read active content" do
    attributes = { name: "  배송 조회  ", shortcut: " DELIV-ery_1 ", body: "안녕하세요.\n배송을 확인해 주세요." }
    assert_no_difference "Message.count" do
      assert_difference "SavedReply.count", 1 do
        create_reply(attributes)
        assert_response :created
      end
    end
    reply = response.parsed_body.fetch("saved_reply")
    assert_equal "배송 조회", reply.fetch("name")
    assert_equal "deliv-ery_1", reply.fetch("shortcut")
    assert_equal attributes[:body], reply.fetch("body")
    assert_equal 0, reply.fetch("version")
    refute reply.fetch("archived_at")
    assert_equal "no-store", response.headers.fetch("Cache-Control")

    get @path, headers: @agent_headers
    assert_response :ok
    assert_equal [reply], response.parsed_body.fetch("saved_replies")
    get @path, headers: @outside_headers
    assert_response :not_found
    get @path
    assert_response :unauthorized
    get @path, params: { include_archived: true }, headers: @agent_headers
    assert_response :not_found

    post @path, params: attributes, headers: @agent_headers, as: :json
    assert_response :not_found
    patch "#{@path}/#{reply.fetch('id')}", params: { version: 0, name: "Changed" }, headers: @agent_headers, as: :json
    assert_response :not_found
    get "#{@other_path}/#{reply.fetch('id')}", headers: @outside_headers
    assert_response :not_found
    patch "#{@other_path}/#{reply.fetch('id')}", params: { version: 0, archived: true }, headers: @outside_headers, as: :json
    assert_response :not_found

    Membership.find_by!(workspace_id: @workspace.id, user_id: @agent.id).destroy!
    get @path, headers: @agent_headers
    assert_response :not_found
  end

  test "search compares normalized titles and slash codes by exact code, then title and id" do
    first = add_reply(name: "AAA 배송", shortcut: "delivery-old", body: "first")
    exact = add_reply(name: "ZZZ 배송", shortcut: "delivery", body: "exact")
    similar = add_reply(name: "AAA 배송", shortcut: "delivery-more", body: "similar")
    add_reply(name: "AAA 배송", shortcut: "billing", body: "unmatched")
    expected = [exact.id, *[first.id, similar.id].sort]

    get @path, params: { q: " DELIVERY ", limit: 1 }, headers: @agent_headers
    assert_response :ok
    assert_equal [expected.first], response.parsed_body.fetch("saved_replies").pluck("id")
    cursor = response.parsed_body.fetch("next_cursor")
    assert cursor.present?

    get @path, params: { q: "delivery", limit: 2, cursor: cursor }, headers: @agent_headers
    assert_response :ok
    assert_equal expected.drop(1), response.parsed_body.fetch("saved_replies").pluck("id")
    assert_nil response.parsed_body.fetch("next_cursor")

    get @path, params: { q: "생성", cursor: cursor }, headers: @agent_headers
    assert_response :unprocessable_content
    get @path, params: { q: "delivery", cursor: cursor }, headers: @admin_headers
    assert_response :unprocessable_content
    get @path, params: { q: "배송".unicode_normalize(:nfd) }, headers: @agent_headers
    assert_response :ok
    assert_equal 4, response.parsed_body.fetch("saved_replies").size
    get @path, params: { q: "%", limit: 50 }, headers: @agent_headers
    assert_response :ok
    assert_empty response.parsed_body.fetch("saved_replies")
  end

  test "versions coordinate archive and rename without reusing a reserved code" do
    reply = add_reply
    path = "#{@path}/#{reply.id}"
    patch path, params: { version: 0, name: "New delivery", body: "Updated body." }, headers: @admin_headers, as: :json
    assert_response :ok
    assert_equal 1, response.parsed_body.dig("saved_reply", "version")

    patch path, params: { version: 0, archived: true }, headers: @admin_headers, as: :json
    assert_response :conflict
    refute reply.reload.archived_at?
    get path, headers: @admin_headers
    assert_response :ok
    assert_equal "Updated body.", response.parsed_body.dig("saved_reply", "body")

    patch path, params: { version: 1, archived: true }, headers: @admin_headers, as: :json
    assert_response :ok
    assert_equal 2, response.parsed_body.dig("saved_reply", "version")
    assert response.parsed_body.dig("saved_reply", "archived_at")
    patch path, params: { version: 2, body: "Stale draft." }, headers: @admin_headers, as: :json
    assert_response :conflict
    assert_equal "Updated body.", reply.reload.body

    get @path, headers: @agent_headers
    assert_response :ok
    assert_empty response.parsed_body.fetch("saved_replies")
    get @path, params: { include_archived: true }, headers: @admin_headers
    assert_response :ok
    assert_equal [reply.id], response.parsed_body.fetch("saved_replies").pluck("id")

    create_reply(name: "Duplicate", shortcut: "DELIVERY", body: "Different")
    assert_response :conflict
    assert_equal "saved_reply_shortcut_taken", response.parsed_body.dig("error", "code")
    post @other_path, params: { name: "New team", shortcut: "DELIVERY", body: "Separate" }, headers: @outside_headers, as: :json
    assert_response :created
  end

  test "validation rejects malformed shortcuts, text, versions and query types" do
    [
      { name: "", shortcut: "delivery", body: "Hello." },
      { name: "Title", shortcut: "/delivery", body: "Hello." },
      { name: "Title", shortcut: "delivery", body: "    " },
      { name: "Title", shortcut: "delivery", body: "🧾" * 4_001 },
      { name: "Title", shortcut: "delivery", body: ["Hello."] }
    ].each do |attributes|
      assert_no_difference "SavedReply.count" do
        create_reply(attributes)
        assert_response :unprocessable_content
      end
    end
    create_reply(name: "Receipt", shortcut: "receipt", body: "🧾" * 4_000)
    assert_response :created
    id = response.parsed_body.dig("saved_reply", "id")
    patch "#{@path}/#{id}", params: { version: 0, archived: true, body: "Mixed operation" }, headers: @admin_headers, as: :json
    assert_response :unprocessable_content
    patch "#{@path}/#{id}", params: { version: "0", body: "String version" }, headers: @admin_headers, as: :json
    assert_response :unprocessable_content
    get @path, params: { q: ["receipt"] }, headers: @agent_headers
    assert_response :unprocessable_content
    get @path, params: { include_archived: "no" }, headers: @admin_headers
    assert_response :unprocessable_content
  end

  private

  def sign_in(workspace, role)
    password = SecureRandom.hex(16)
    user = User.create!(email: "#{SecureRandom.hex(6)}@example.test", password: password)
    Membership.create!(workspace: workspace, user: user, role: role)
    post "/api/v1/agent/sessions", params: { email: user.email, password: password }, as: :json
    assert_response :created
    [user, { "Authorization" => "Bearer #{response.parsed_body.fetch('token')}" }]
  end

  def create_reply(attributes)
    post @path, params: attributes, headers: @admin_headers, as: :json
  end

  def add_reply(name: "Delivery", shortcut: "delivery", body: "A saved reply.")
    SavedReply.create!(workspace: @workspace, name: name, shortcut: shortcut, body: body)
  end
end
