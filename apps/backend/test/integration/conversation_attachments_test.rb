require "test_helper"
require "digest"
require "tmpdir"
require "zlib"

class ConversationAttachmentsTest < ActionDispatch::IntegrationTest
  UPLOAD = "/api/v1/attachments/uploads"
  VISITOR_MESSAGES = "/api/v1/visitor/conversation/messages"

  setup do
    @directory = Dir.mktmpdir("helpdesk-attachment-tests")
    Rails.configuration.x.attachment_store = -> { AttachmentStore::Local.new(@directory) }
    @workspace = Workspace.create!(name: "Attachments")
    @inbox = Inbox.create!(workspace: @workspace, name: "Site")
    @visitor, @visitor_token = VisitorSession.issue!(inbox: @inbox)
    @agent = User.create!(email: "attachment-agent@example.test", password: "long-enough-password")
    Membership.create!(workspace: @workspace, user: @agent, role: :agent)
    @agent_session, @agent_token = AgentSession.issue!(user: @agent)
    @png = png_chunk("IHDR", [1, 1, 8, 2, 0, 0, 0].pack("NNC5")) +
      png_chunk("IDAT", Zlib.deflate("\0\xED\x7D\x45".b)) + png_chunk("IEND", "".b)
    @png = "\x89PNG\r\n\x1A\n".b + @png
  end

  teardown do
    Rails.configuration.x.attachment_store = nil
    FileUtils.remove_entry_secure(@directory)
  end

  test "a first file-only message creates once, only enabled audiences can fetch it and unknown sessions cannot bind it" do
    retry_id = SecureRandom.uuid
    uploaded = upload(@visitor_token, bytes: @png, name: "영수증.png", upload_id: retry_id)
    repeated = upload(@visitor_token, bytes: @png, name: "영수증.png", upload_id: retry_id, status: 200)
    assert_equal uploaded, repeated
    upload(@visitor_token, bytes: @png, name: "다른이름.png", upload_id: retry_id, status: 409)
    assert_nil @visitor.reload.conversation
    assert_equal 0, OutboxEvent.where(workspace: @workspace).count
    fetch(uploaded, @visitor_token, status: 404)

    wrong_session, wrong_token = VisitorSession.issue!(inbox: @inbox)
    payload = { client_message_id: SecureRandom.uuid, body: "", attachment_ids: [uploaded.fetch("id")] }
    send_visitor(wrong_token, payload, status: 422)
    assert_nil wrong_session.reload.conversation

    original = send_visitor(@visitor_token, payload, status: 201)
    assert_equal [uploaded], original.fetch("attachments")
    assert_equal "", original.fetch("body")
    assert_equal original, send_visitor(@visitor_token, payload, status: 200)
    other_upload = upload(@visitor_token, bytes: @png, name: "교체.png")
    send_visitor(@visitor_token, payload.merge(attachment_ids: [other_upload.fetch("id")]), status: 409)
    conversation = @visitor.reload.conversation
    assert_equal 1, conversation.messages.count
    assert_equal 1, OutboxEvent.where(conversation:, event_type: "message.created").count
    assert_equal 1, conversation.reload.last_customer_message_position

    fetch(uploaded, @visitor_token, status: 200)
    assert_equal @png, response.body.b
    assert_match "attachment", response.headers.fetch("Content-Disposition")
    assert_equal "no-store", response.headers.fetch("Cache-Control")
    assert_equal "nosniff", response.headers.fetch("X-Content-Type-Options")
    fetch(uploaded, @agent_token, status: 200, preview: true)
    assert_equal "image/jpeg", response.media_type
    assert response.body.b.start_with?("\xFF\xD8\xFF".b)
    refute_equal @png, response.body.b
    fetch(uploaded, wrong_token, status: 404)
    fetch(uploaded, nil, status: 401)
    Membership.find_by!(workspace: @workspace, user: @agent).destroy!
    fetch(uploaded, @agent_token, status: 404)
  end

  test "an agent can send ordered originals and cleanup removes only expired drafts" do
    conversation_id = send_visitor(@visitor_token, { client_message_id: SecureRandom.uuid, body: "정보가 필요해요" }, status: 201).fetch("conversation_id")
    pdf = minimal_pdf
    certificate = upload(@agent_token, bytes: pdf, name: "receipt.pdf", audience: "agent", conversation_id:)
    image = upload(@agent_token, bytes: @png, name: "image.png", audience: "agent", conversation_id:)
    discard = upload(@agent_token, bytes: @png, name: "discard.png", audience: "agent", conversation_id:)
    ids = [certificate, image].map { |file| file.fetch("id") }
    payload = { client_message_id: SecureRandom.uuid, body: "확인해주세요.", attachment_ids: ids }
    post "/api/v1/workspaces/#{@workspace.id}/conversations/#{conversation_id}/messages", params: payload,
      headers: auth(@agent_token), as: :json
    assert_response :created
    reply = response.parsed_body.fetch("message")
    assert_equal ids, reply.fetch("attachments").pluck("id")

    fetch(certificate, @visitor_token, status: 200)
    assert_equal Digest::SHA256.hexdigest(pdf), Digest::SHA256.hexdigest(response.body.b)
    fetch(certificate, @visitor_token, status: 404, preview: true)
    expire = [discard.fetch("id"), image.fetch("id")]
    ConversationAttachment.where(id: expire).update_all(expires_at: 1.minute.ago)
    PruneConversationAttachmentsJob.new.perform
    refute ConversationAttachment.exists?(discard.fetch("id"))
    assert_raises(Errno::ENOENT) { AttachmentStore.current.read(discard.fetch("id"), preview: false) }
    fetch(image, @visitor_token, status: 200)
    assert_equal @png, response.body.b
  end

  test "masquerading and corrupt files, request size, stale drafts and repeated attempts are bounded" do
    upload(@visitor_token, bytes: @png, name: "mismatch.pdf", status: 422)
    upload(@visitor_token, bytes: @png.byteslice(0, 20), name: "corrupt.png", status: 422)
    assert_equal 0, ConversationAttachment.where(state: "ready").count
    post UPLOAD, params: "x" * (11.megabytes + 1), headers: auth(@visitor_token).merge("Content-Type" => "multipart/form-data; boundary=xx")
    assert_response 413
    file = upload(@visitor_token, bytes: @png, name: "expired.png")
    ConversationAttachment.find(file.fetch("id")).update!(expires_at: 1.minute.ago)
    send_visitor(@visitor_token, { client_message_id: SecureRandom.uuid, body: "", attachment_ids: [file.fetch("id")] }, status: 422)
    assert_nil @visitor.reload.conversation

    AttachmentUploadLimit.where(bucket: "visitor:#{@visitor.id}").update_all(count: 20)
    upload(@visitor_token, bytes: @png, name: "limited.png", status: 429)
    assert_equal "60", response.headers.fetch("Retry-After")
  end

  test "a verified member can read a linked image on a second device in the same inbox" do
    source = IdentitySource.create!(workspace: @workspace, name: "Members", signing_key_ciphertext: "test")
    @inbox.update!(identity_source: source)
    second_inbox = Inbox.create!(workspace: @workspace, identity_source: source, name: "Other site")
    contact = Contact.create!(workspace: @workspace, identity_source: source, external_member_id: "member")
    wrong_contact = Contact.create!(workspace: @workspace, identity_source: source, external_member_id: "other")
    _primary, primary_token = VisitorSession.issue_member!(inbox: @inbox, contact:)
    other_device, secondary_token = VisitorSession.issue_member!(inbox: @inbox, contact:)
    _other, wrong_contact_token = VisitorSession.issue_member!(inbox: @inbox, contact: wrong_contact)
    _other_inbox, wrong_inbox_token = VisitorSession.issue_member!(inbox: second_inbox, contact:)

    image = upload(primary_token, bytes: @png, name: "member.png")
    send_visitor(primary_token, { client_message_id: SecureRandom.uuid, body: "", attachment_ids: [image.fetch("id")] }, status: 201)
    fetch(image, secondary_token, status: 200)
    assert_equal @png, response.body.b
    fetch(image, wrong_contact_token, status: 404)
    fetch(image, wrong_inbox_token, status: 404)
    other_device.revoke!
    fetch(image, secondary_token, status: 401)
  end

  test "JPEG and WebP originals are accepted while oversized message sets remain unlinked" do
    original = File.join(@directory, "source.png")
    File.binwrite(original, @png)
    images = %w[jpg webp].map do |extension|
      path = File.join(@directory, "source.#{extension}")
      assert system("vips", "copy", original, path, out: File::NULL, err: File::NULL)
      upload(@visitor_token, bytes: File.binread(path), name: "camera.#{extension}")
    end
    assert_equal %w[image/jpeg image/webp], images.pluck("content_type")
    large_drafts = Array.new(3) do
      upload(@visitor_token, bytes: @png, name: "part.png").fetch("id")
    end
    ConversationAttachment.where(id: large_drafts).update_all(byte_size: 9.megabytes)
    send_visitor(@visitor_token, { client_message_id: SecureRandom.uuid, body: "", attachment_ids: large_drafts }, status: 422)
    assert_nil @visitor.reload.conversation
    assert_equal 3, ConversationAttachment.draft.where(id: large_drafts).count
  end

  private

  def auth(token)
    token ? { "Authorization" => "Bearer #{token}" } : {}
  end

  def send_visitor(token, payload, status:)
    post VISITOR_MESSAGES, params: payload, headers: auth(token), as: :json
    assert_response status
    response.parsed_body["message"]
  end

  def upload(token, bytes:, name:, status: 201, audience: "visitor", conversation_id: nil, upload_id: SecureRandom.uuid)
    path = File.join(@directory, name)
    File.binwrite(path, bytes)
    post UPLOAD, params: { file: Rack::Test::UploadedFile.new(path, "application/octet-stream"),
      client_upload_id: upload_id, audience:, conversation_id:, workspace_id: @workspace.id }.compact,
      headers: auth(token)
    assert_response status, response.body
    response.parsed_body["attachment"]
  end

  def fetch(file, token, status:, preview: false)
    get "/api/v1/attachments/#{file.fetch('id')}", params: preview ? { preview: "1" } : {}, headers: auth(token)
    assert_response status
  end

  def png_chunk(type, data)
    data = type.b + data
    [data.bytesize - 4].pack("N") + data + [Zlib.crc32(data)].pack("N")
  end

  def minimal_pdf
    document = "%PDF-1.4\n".b
    objects = ["<< /Type /Catalog /Pages 2 0 R >>", "<< /Type /Pages /Count 1 /Kids [3 0 R] >>",
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] /Resources << >> >>"]
    offsets = objects.each_with_index.map do |object, index|
      document.bytesize.tap { document << "#{index + 1} 0 obj\n#{object}\nendobj\n" }
    end
    xref = document.bytesize
    document << "xref\n0 4\n0000000000 65535 f \n"
    offsets.each { |offset| document << format("%010d 00000 n \n", offset) }
    document << "trailer\n<< /Size 4 /Root 1 0 R >>\nstartxref\n#{xref}\n%%EOF\n"
  end
end
