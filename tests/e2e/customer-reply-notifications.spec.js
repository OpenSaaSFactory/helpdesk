import { execFileSync } from "node:child_process";
import { createHmac, randomUUID } from "node:crypto";
import { readFileSync } from "node:fs";
import { createServer } from "node:http";
import { fileURLToPath } from "node:url";
import { expect, test } from "@playwright/test";

const repository = fileURLToPath(new URL("../../", import.meta.url));
const address = new URL(process.env.HELPDESK_E2E_URL ?? "http://127.0.0.1:43006");
const mailbox = new URL(process.env.HELPDESK_E2E_SMTP_UI ?? "http://127.0.0.1:43016");
const project = process.env.HELPDESK_E2E_PROJECT;
const visitorMessages = "/api/v1/visitor/conversation/messages";
const seed = readFileSync(new URL("./seed.rb", import.meta.url), "utf8");
const inboxFrame = 'iframe[title="Helpdesk 대화"]';
const codeSubject = "상담 이메일 인증 코드";
const replySubject = "상담 답변이 도착했습니다";

test.skip(!process.env.HELPDESK_E2E_CUSTOMER_REPLY || !project, "Use the customer reply SMTP test installation.");

function setup() {
  for (const url of [address, mailbox]) {
    if (!["127.0.0.1", "localhost", "[::1]"].includes(url.hostname)) {
      throw new Error("This test requires disposable local Helpdesk and SMTP services.");
    }
  }
  const output = execFileSync("docker", ["compose", "-p", project, "exec", "-T", "backend", "bin/rails", "runner", "-"],
    { cwd: repository, input: seed, encoding: "utf8" });
  const line = output.split("\n").find(value => value.startsWith("HELPDESK_E2E_SEED="));
  return JSON.parse(line.slice("HELPDESK_E2E_SEED=".length));
}

function responseFor(page, path, method = "POST") {
  return page.waitForResponse(response => new URL(response.url()).pathname === path && response.request().method() === method);
}

async function signIn(agent, fixture) {
  await agent.goto(address.href);
  await agent.getByTestId("agent-email").fill(fixture.email);
  await agent.getByTestId("agent-password").fill(fixture.password);
  const login = responseFor(agent, "/api/v1/agent/sessions");
  await agent.getByTestId("agent-signin").click();
  await expect(agent.getByTestId("agent-connection")).toHaveText("실시간 연결");
  return { Authorization: `Bearer ${(await (await login).json()).token}` };
}

async function visitSite(inboxId, member) {
  const server = createServer((request, response) => {
    if (member && request.url === "/identity") {
      const now = Math.floor(Date.now() / 1000);
      const subject = request.headers.cookie?.includes("different_account=1") ? "different" : "original";
      const data = [{ alg: "HS256", typ: "JWT" }, { iss: member.source, aud: inboxId, sub: subject, iat: now, exp: now + 120 }]
        .map(value => Buffer.from(JSON.stringify(value)).toString("base64url")).join(".");
      const signature = createHmac("sha256", member.key).update(data).digest("base64url");
      response.writeHead(200, { "Content-Type": "application/json", "Cache-Control": "no-store" });
      return response.end(JSON.stringify({ identity_token: data + "." + signature }));
    }
    const delayed = member && request.headers.cookie?.includes("delay_identity=1");
    const identify = member ? `${delayed ? '<button id="test-signin">사이트 로그인</button>' : ''}<script>
      window.addEventListener('helpdesk:ready', event => {
        const signIn = () => window.HelpdeskWidget.identify(event.detail.inboxId,
          async () => (await (await fetch('/identity')).json()).identity_token);
        const button = document.querySelector('#test-signin');
        if (button) button.onclick = () => { button.hidden = true; signIn(); };
        else signIn();
      });
    </script>` : "";
    response.writeHead(200, { "Content-Type": "text/html; charset=utf-8" });
    response.end(`<!doctype html><html lang="ko"><meta charset="utf-8"><title>고객 지원 사이트</title><h1>고객 지원 사이트</h1>
      ${identify}<script defer src="${address.origin}/widget/embed.js" data-inbox-id="${inboxId}"></script></html>`);
  });
  await new Promise((resolve, reject) => {
    server.once("error", reject);
    server.listen(0, "127.0.0.1", resolve);
  });
  return { server, url: `http://127.0.0.1:${server.address().port}/support` };
}

async function configure(agent, fixture, site, member) {
  await agent.getByTestId("workspace-settings").click();
  const path = `/api/v1/workspaces/${fixture.workspace_id}`;
  if (member) {
    await agent.getByTestId("identity-source-name").fill("회원 지원 사이트");
    const created = responseFor(agent, path + "/identity_sources");
    await agent.getByTestId("identity-source-create").click();
    const response = await created;
    expect(response.status()).toBe(201);
    const { identity_source: source, signing_key: key } = await response.json();
    Object.assign(member, { source: source.id, key });
    const bound = responseFor(agent, `${path}/inboxes/${fixture.inbox_id}/identity_source`, "PATCH");
    await agent.getByTestId(`inbox-identity-source-${fixture.inbox_id}`).selectOption(source.id);
    expect((await bound).ok()).toBe(true);
  }
  await agent.getByTestId(`reply-setting-enabled-${fixture.inbox_id}`).check();
  await agent.locator(`#reply-setting-url-${fixture.inbox_id}`).fill(site.url);
  const saved = responseFor(agent, `${path}/inboxes/${fixture.inbox_id}/customer_reply_notifications`, "PATCH");
  await agent.getByTestId(`reply-setting-save-${fixture.inbox_id}`).click();
  expect((await saved).ok()).toBe(true);
  await agent.getByRole("button", { name: "상담함", exact: true }).click();
}

async function receive(request, recipient, subject) {
  const response = await request.get(new URL("/api/v1/messages?limit=200", mailbox).href);
  expect(response.ok()).toBe(true);
  const { messages } = await response.json();
  return messages.filter(message => message.Subject === subject && message.To.some(entry => entry.Address === recipient));
}

async function messageAt(request, recipient, subject, number = 1) {
  await expect.poll(async () => (await receive(request, recipient, subject)).length, { timeout: 18000 }).toBe(number);
  const mails = await receive(request, recipient, subject);
  const response = await request.get(new URL(`/api/v1/message/${mails[0].ID}`, mailbox).href);
  expect(response.ok()).toBe(true);
  return (await response.json()).Text;
}

function emailCode(message) {
  const code = message.match(/^[0-9]{6}\s*$/m)?.[0].trim();
  expect(Boolean(code)).toBe(true);
  return code;
}

function emailLink(message, action) {
  const link = message.split(/\s+/).find(part => part.startsWith(`${address.origin}/customer/reply#${action}=`));
  expect(Boolean(link)).toBe(true);
  return link;
}

async function openWidget(page, url) {
  await page.goto(url);
  await page.getByRole("button", { name: "고객 지원 문의하기" }).click();
  return page.frameLocator(inboxFrame);
}

async function sendFromWidget(page, widget, body) {
  const sent = responseFor(page, visitorMessages);
  await widget.getByRole("textbox", { name: "메시지" }).fill(body);
  await widget.getByRole("button", { name: "보내기" }).click();
  const response = await sent;
  expect(response.status()).toBe(201);
  return (await response.json()).message.conversation_id;
}

async function enableNotifications(widget, email, request) {
  await widget.getByRole("button", { name: "이메일로 답변 알림 받기" }).click();
  await widget.getByLabel("이메일 주소").fill(email);
  await widget.getByRole("button", { name: "인증 코드 받기" }).click();
  const code = emailCode(await messageAt(request, email, codeSubject));
  await widget.getByLabel("이메일 인증 코드").fill(code);
  await widget.getByRole("button", { name: "알림 켜기", exact: true }).click();
  await expect(widget.getByText("이 상담의 답변 알림을 켰어요.", { exact: true })).toBeVisible();
  await widget.getByRole("button", { name: "이메일 답변 알림 설정" }).click();
}

async function answer(agent, fixture, id, body) {
  const path = `/api/v1/workspaces/${fixture.workspace_id}/conversations/${id}/messages`;
  const saved = responseFor(agent, path);
  await agent.getByTestId("reply-body").fill(body);
  await agent.getByTestId("reply-send").click();
  expect((await saved).status()).toBe(201);
}

async function screenshot(page, testInfo, name) {
  const path = testInfo.outputPath(name + ".png");
  await page.screenshot({ path, animations: "disabled" });
  await testInfo.attach(name, { path, contentType: "image/png" });
}

test("guest gets one real email and can reopen, answer and unsubscribe from a fresh browser", async ({ page: agent, browser, request }, testInfo) => {
  const fixture = setup();
  const site = await visitSite(fixture.inbox_id);
  const customerContext = await browser.newContext();
  const returnContext = await browser.newContext({ viewport: { width: 1240, height: 850 } });
  const recipient = `guest-${randomUUID()}@example.test`;
  try {
    await signIn(agent, fixture);
    await configure(agent, fixture, site);
    const customer = await customerContext.newPage();
    const widget = await openWidget(customer, site.url);
    const id = await sendFromWidget(customer, widget, "주문 배송 날짜를 확인하고 싶어요.");
    await enableNotifications(widget, recipient, request);
    await widget.getByRole("button", { name: "고객 지원 대화 닫기" }).click();
    await customer.close();

    await agent.getByTestId(`conversation-${id}`).click();
    await answer(agent, fixture, id, "금요일에 출고됩니다.");
    await answer(agent, fixture, id, "배송이 시작되면 주문 화면에서 확인하실 수 있어요.");
    const mail = await messageAt(request, recipient, replySubject);
    expect(mail).not.toContain("금요일에 출고됩니다.");
    expect(mail).not.toContain("배송이 시작되면");
    const reply = emailLink(mail, "reply");
    const unsubscribe = emailLink(mail, "unsubscribe");

    const originalAgain = await customerContext.newPage();
    await originalAgain.goto(reply);
    await originalAgain.getByTestId("reply-return-support").click();
    await expect(originalAgain.frameLocator(inboxFrame).getByText("금요일에 출고됩니다.")).toBeVisible();
    await originalAgain.close();

    const returning = await returnContext.newPage();
    await returning.goto(reply);
    await expect(returning.getByText("금요일에 출고됩니다.")).toHaveCount(0);
    await returning.getByLabel("알림을 받은 이메일 주소").fill(recipient);
    await returning.getByRole("button", { name: "인증 코드 받기" }).click();
    const newCode = emailCode(await messageAt(request, recipient, codeSubject, 2));
    await returning.getByLabel("이메일 인증 코드").fill(newCode);
    const issued = responseFor(returning, "/api/v1/customer_reply/session");
    await returning.getByRole("button", { name: "상담 확인", exact: true }).click();
    const session = await issued;
    expect(session.status()).toBe(201);
    const { token } = await session.json();
    await expect(returning.getByTestId("reply-return-messages").getByText("금요일에 출고됩니다.")).toBeVisible();
    await screenshot(returning, testInfo, "customer-reply-guest-return");
    await returning.emulateMedia({ reducedMotion: "reduce" });
    for (const viewport of [{ width: 375, height: 667 }, { width: 667, height: 375 }]) {
      await returning.setViewportSize(viewport);
      expect(await returning.evaluate(() => document.documentElement.scrollWidth)).toBe(viewport.width);
      await expect(returning.getByRole("button", { name: "보내기" })).toBeVisible();
    }
    await returning.getByLabel("추가 메시지").fill("안내 감사합니다. 배송을 기다릴게요.");
    await returning.getByRole("button", { name: "보내기" }).click();
    await expect(agent.getByTestId("agent-message-list").getByText("안내 감사합니다. 배송을 기다릴게요.")).toBeVisible();
    expect(await receive(request, recipient, replySubject)).toHaveLength(1);

    const settings = await returnContext.newPage();
    await settings.goto(unsubscribe);
    const history = new URL("/api/v1/customer_reply/messages", address).href;
    const auth = { Authorization: `Bearer ${token}` };
    expect((await request.get(history, { headers: auth })).ok()).toBe(true);
    await settings.getByRole("button", { name: "알림 끄기", exact: true }).click();
    await expect(settings.getByText("이 상담의 답변 이메일을 껐어요.", { exact: true })).toBeVisible();
    expect((await request.get(history, { headers: auth })).status()).toBe(401);
  } finally {
    await Promise.all([customerContext.close(), returnContext.close()]);
    site.server.close();
  }
});

test("private note and mention stay with agents during a handoff and email recovery", async ({ page: agent, browser, request }, testInfo) => {
  const fixture = setup();
  const site = await visitSite(fixture.inbox_id);
  const teammateContext = await browser.newContext({ viewport: { width: 1280, height: 850 } });
  const customerContext = await browser.newContext();
  const returnContext = await browser.newContext();
  const recipient = `handoff-${randomUUID()}@example.test`;
  const question = "반품을 접수했는데 환불은 언제 되나요?";
  const noteText = "반품 입고 확인 완료. 환불 승인 상태를 확인해 주세요.";
  const publicReply = "반품이 확인되어 환불을 접수했습니다.";
  try {
    const agentAuth = await signIn(agent, fixture);
    await configure(agent, fixture, site);
    const teammate = await teammateContext.newPage();
    const teammateAuth = await signIn(teammate, { ...fixture, email: fixture.teammate_email });
    await teammate.getByTestId("agent-notifications").click();
    const list = teammate.getByTestId("agent-notification-list");
    const customer = await customerContext.newPage();
    const customerEvents = [];
    let customerSubscribed = false;
    customer.on("websocket", socket => {
      if (new URL(socket.url()).pathname !== "/cable") return;
      socket.on("framereceived", ({ payload }) => {
        const { type, message } = JSON.parse(payload.toString());
        if (type === "confirm_subscription") customerSubscribed = true;
        if (message) customerEvents.push(message);
      });
    });
    const widget = await openWidget(customer, site.url);
    const id = await sendFromWidget(customer, widget, question);
    await enableNotifications(widget, recipient, request);
    await expect.poll(() => customerSubscribed).toBe(true);

    const workspace = `/api/v1/workspaces/${fixture.workspace_id}`;
    const conversation = `${workspace}/conversations/${id}`;
    await agent.getByTestId(`conversation-${id}`).click();
    const assignToAuthor = responseFor(agent, conversation, "PATCH");
    await agent.getByTestId("assignee-select").selectOption(fixture.agent_id);
    expect((await assignToAuthor).ok()).toBe(true);
    await agent.getByTestId("reply-body").fill("답변 작성 중");
    await agent.getByTestId("internal-note-mode").click();
    const noteBody = agent.getByTestId("internal-note-body");
    await noteBody.fill(`${noteText} @${fixture.teammate_email.slice(0, 8)}`);
    await agent.getByTestId(`internal-note-mention-${fixture.teammate_id}`).click();
    await agent.getByTestId("public-reply-mode").click();
    await expect(agent.getByTestId("reply-body")).toHaveValue("답변 작성 중");
    await agent.getByTestId("internal-note-mode").click();
    await expect(noteBody).toHaveValue(new RegExp(fixture.teammate_email));
    await screenshot(agent, testInfo, "helpdesk-note-composer");
    const noteSaved = responseFor(agent, `${conversation}/notes`);
    await agent.getByTestId("internal-note-send").click();
    const write = await noteSaved;
    expect(write.status()).toBe(201);
    const { entry: note } = await write.json();
    await expect(agent.getByTestId(`agent-internal-note-${note.id}`)).toContainText(noteText);
    await expect(list.getByText("내부 메모에 멘션됨", { exact: true })).toBeVisible();

    const handoff = responseFor(agent, conversation, "PATCH");
    await agent.getByTestId("assignee-select").selectOption(fixture.teammate_id);
    expect((await handoff).ok()).toBe(true);
    await expect(list.getByText("담당 상담 배정", { exact: true })).toBeVisible();
    const notifications = new URL(`${workspace}/notifications`, address).href;
    const teammateNotifications = await (await request.get(notifications, { headers: teammateAuth })).json();
    const mentions = teammateNotifications.notifications.filter(item => item.type === "conversation_mentioned");
    expect(mentions).toHaveLength(1);
    const [mention] = mentions;
    expect(mention).toMatchObject({ conversation_id: id, timeline_entry_id: note.id, read_at: null });
    const authorNotifications = await (await request.get(notifications, { headers: agentAuth })).json();
    expect(authorNotifications.notifications.some(item => item.type === "conversation_mentioned")).toBe(false);

    await teammate.reload();
    await expect(teammate.getByTestId("agent-connection")).toHaveText("실시간 연결");
    await teammate.getByTestId("agent-notifications").click();
    const mentionButton = teammate.getByTestId(`agent-notification-${mention.id}`);
    await expect(mentionButton).toBeVisible();
    await screenshot(teammate, testInfo, "helpdesk-mention-inbox");
    await mentionButton.click();
    const openedNote = teammate.getByTestId(`agent-internal-note-${note.id}`);
    await expect(openedNote).toContainText(noteText);
    await expect(openedNote).toBeFocused();
    const history = teammate.getByTestId("agent-message-list");
    await expect(history.getByText(question)).toBeVisible();
    const timeline = await (await request.get(new URL(`${conversation}/timeline`, address).href, { headers: teammateAuth })).json();
    const assigned = timeline.entries.filter(item => item.kind === "assignment_changed");
    expect(assigned).toHaveLength(2);
    expect(assigned[1]).toMatchObject({
      actor: { user_id: fixture.agent_id }, previous_assignee: { user_id: fixture.agent_id }, assignee: { user_id: fixture.teammate_id },
    });
    await expect(teammate.getByTestId(`agent-assignment-event-${assigned[1].id}`)).toContainText(fixture.teammate_email);
    await screenshot(teammate, testInfo, "helpdesk-private-handoff");

    await expect(widget.getByText(question, { exact: true })).toBeVisible();
    await expect(widget.getByText(noteText, { exact: false })).toHaveCount(0);
    expect(customerEvents.some(event => event.conversation_id === id &&
      (event.type === "conversation.timeline_changed" || event.type === "conversation.changed"))).toBe(false);
    expect(JSON.stringify(customerEvents)).not.toContain(note.id);
    expect(await receive(request, recipient, replySubject)).toHaveLength(0);
    await widget.getByRole("button", { name: "고객 지원 대화 닫기" }).click();
    await customer.close();

    await answer(teammate, fixture, id, publicReply);
    const mail = await messageAt(request, recipient, replySubject);
    expect(mail).not.toContain(noteText);
    const returning = await returnContext.newPage();
    await returning.goto(emailLink(mail, "reply"));
    await returning.getByLabel("알림을 받은 이메일 주소").fill(recipient);
    await returning.getByRole("button", { name: "인증 코드 받기" }).click();
    await returning.getByLabel("이메일 인증 코드").fill(emailCode(await messageAt(request, recipient, codeSubject, 2)));
    await returning.getByRole("button", { name: "상담 확인", exact: true }).click();
    const recovered = returning.getByTestId("reply-return-messages");
    await expect(recovered.getByText(publicReply)).toBeVisible();
    await expect(recovered.getByText(noteText, { exact: false })).toHaveCount(0);
    await expect(recovered.getByText(fixture.teammate_email, { exact: false })).toHaveCount(0);
    await screenshot(returning, testInfo, "helpdesk-customer-after-handoff");

    const notesUrl = new URL(`${conversation}/notes`, address).href;
    for (let index = 1; index <= 50; index++) {
      const response = await request.post(notesUrl, {
        headers: agentAuth, data: { client_request_id: randomUUID(), body: `후속 내부 기록 ${index}` },
      });
      expect(response.status()).toBe(201);
    }
    const latest = await (await request.get(new URL(`${conversation}/timeline`, address).href, { headers: teammateAuth })).json();
    expect(latest.entries.some(entry => entry.id === note.id)).toBe(false);
    await teammate.reload();
    await expect(teammate.getByTestId("agent-connection")).toHaveText("실시간 연결");
    await teammate.getByTestId("agent-notifications").click();
    await mentionButton.click();
    await expect(openedNote).toBeFocused();
    await expect(teammate.getByTestId("timeline-load-newer")).toBeVisible();
  } finally {
    await Promise.all([teammateContext.close(), customerContext.close(), returnContext.close()]);
    site.server.close();
  }
});

function evidencePdf() {
  let text = "%PDF-1.4\n";
  const objects = ["<< /Type /Catalog /Pages 2 0 R >>", "<< /Type /Pages /Count 1 /Kids [3 0 R] >>",
    "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] /Resources << >> >>"];
  const offsets = objects.map((object, index) => {
    const offset = Buffer.byteLength(text);
    text += `${index + 1} 0 obj\n${object}\nendobj\n`;
    return offset;
  });
  const xref = Buffer.byteLength(text);
  text += `xref\n0 4\n0000000000 65535 f \n${offsets.map(offset => `${String(offset).padStart(10, "0")} 00000 n \n`).join("")}`;
  text += `trailer\n<< /Size 4 /Root 1 0 R >>\nstartxref\n${xref}\n%%EOF\n`;
  return Buffer.from(text);
}

test("attachments survive upload retry, widget reconnect and authenticated email return", async ({ page: agent, browser, request }, testInfo) => {
  const fixture = setup();
  const site = await visitSite(fixture.inbox_id);
  const customerContext = await browser.newContext();
  const returnContext = await browser.newContext();
  const recipient = `attachment-${randomUUID()}@example.test`;
  const document = evidencePdf();
  try {
    await signIn(agent, fixture);
    await configure(agent, fixture, site);
    const customer = await customerContext.newPage();
    const widget = await openWidget(customer, site.url);
    const image = await customer.getByRole("heading", { name: "고객 지원 사이트" }).screenshot();
    const uploadPattern = "**/api/v1/attachments/uploads";
    await customer.route(uploadPattern, route => route.abort(), { times: 1 });
    await widget.getByLabel("파일 첨부").setInputFiles({ name: "문의화면.png", mimeType: "image/png", buffer: image });
    await widget.getByRole("button", { name: "다시 올리기" }).click();
    await expect(widget.getByText("첨부 준비 완료")).toBeVisible();
    const sent = responseFor(customer, visitorMessages);
    await widget.getByRole("button", { name: "보내기", exact: true }).click();
    const response = await sent;
    expect(response.status()).toBe(201);
    const { message } = await response.json();
    const id = message.conversation_id;
    expect(message.body).toBe("");
    expect(message.attachments[0].filename).toBe("문의화면.png");
    const privateLink = new URL(`/api/v1/attachments/${message.attachments[0].id}`, address);
    expect((await request.get(privateLink.href)).status()).toBe(401);
    await enableNotifications(widget, recipient, request);
    await widget.getByRole("button", { name: "고객 지원 대화 닫기" }).click();
    await customer.close();

    await agent.getByTestId(`conversation-${id}`).click();
    await expect(agent.getByTestId(`conversation-${id}`).getByText("첨부파일", { exact: true })).toBeVisible();
    await expect(agent.getByRole("img", { name: "문의화면.png 미리보기" })).toBeVisible();
    await agent.getByLabel("파일 첨부").setInputFiles([
      { name: "확인화면.png", mimeType: "image/png", buffer: image },
      { name: "영수증.pdf", mimeType: "application/pdf", buffer: document },
    ]);
    await expect(agent.getByText("첨부 준비 완료")).toHaveCount(2);
    await screenshot(agent, testInfo, "helpdesk-attachment-composer");
    await answer(agent, fixture, id, "확인한 화면과 영수증을 보냅니다.");
    const mail = await messageAt(request, recipient, replySubject);
    expect(mail).not.toContain("영수증.pdf");
    if (process.env.HELPDESK_E2E_ATTACHMENT_RESTART === "1") {
      execFileSync("docker", ["compose", "-p", project, "restart", "backend"], { cwd: repository, stdio: "pipe" });
      const health = new URL("/up", address).href;
      await expect.poll(async () => (await request.get(health)).status()).toBe(200);
    }
    const reconnected = await customerContext.newPage();
    const reopenedWidget = await openWidget(reconnected, site.url);
    await expect(reopenedWidget.getByRole("img", { name: "확인화면.png 미리보기" })).toBeVisible();
    const download = reconnected.waitForEvent("download");
    await reopenedWidget.getByRole("button", { name: "영수증.pdf 내려받기" }).click();
    expect(readFileSync(await (await download).path())).toEqual(document);
    await screenshot(reconnected, testInfo, "helpdesk-attachment-widget");

    const returning = await returnContext.newPage();
    await returning.goto(emailLink(mail, "reply"));
    await returning.getByLabel("알림을 받은 이메일 주소").fill(recipient);
    await returning.getByRole("button", { name: "인증 코드 받기" }).click();
    await returning.getByLabel("이메일 인증 코드").fill(emailCode(await messageAt(request, recipient, codeSubject, 2)));
    await returning.getByRole("button", { name: "상담 확인", exact: true }).click();
    const journal = returning.getByTestId("reply-return-messages");
    await expect(journal.getByRole("button", { name: "영수증.pdf 내려받기" })).toBeVisible();
    const returnedDownload = returning.waitForEvent("download");
    await journal.getByRole("button", { name: "영수증.pdf 내려받기" }).click();
    expect(readFileSync(await (await returnedDownload).path())).toEqual(document);
    await returning.getByLabel("파일 첨부").setInputFiles({ name: "추가증빙.pdf", mimeType: "application/pdf", buffer: document });
    await expect(returning.getByText("첨부 준비 완료")).toBeVisible();
    await returning.getByRole("button", { name: "보내기", exact: true }).click();
    await expect(agent.getByRole("button", { name: "추가증빙.pdf 내려받기" })).toBeVisible();
    await screenshot(returning, testInfo, "helpdesk-attachment-email-return");
  } finally {
    await Promise.all([customerContext.close(), returnContext.close()]);
    site.server.close();
  }
});

test("member reads without email on a second browser and an offline alert opens the older thread", async ({ page: agent, browser, request }, testInfo) => {
  const fixture = setup();
  const member = {};
  const site = await visitSite(fixture.inbox_id, member);
  const firstContext = await browser.newContext();
  const secondContext = await browser.newContext({ viewport: { width: 1240, height: 850 } });
  const wrongContext = await browser.newContext();
  const recipient = `member-${randomUUID()}@example.test`;
  try {
    const agentAuth = await signIn(agent, fixture);
    await configure(agent, fixture, site, member);
    const first = await firstContext.newPage();
    const firstWidget = await openWidget(first, site.url);
    const initial = await sendFromWidget(first, firstWidget, "지난 주문을 확인해 주세요.");
    await enableNotifications(firstWidget, recipient, request);
    await firstWidget.getByRole("button", { name: "고객 지원 대화 닫기" }).click();

    const second = await secondContext.newPage();
    const secondWidget = await openWidget(second, site.url);
    await expect(secondWidget.getByText("지난 주문을 확인해 주세요.", { exact: true })).toBeVisible();
    const readReceipt = second.waitForResponse(response => new URL(response.url()).pathname.endsWith("/reply_presence") &&
      response.request().method() === "PATCH" && response.request().postDataJSON()?.message_id && response.status() === 204);
    await agent.getByTestId(`conversation-${initial}`).click();
    await answer(agent, fixture, initial, "사이트에서 보는 동안 드린 답변입니다.");
    await expect(secondWidget.getByText("사이트에서 보는 동안 드린 답변입니다.")).toBeVisible();
    await readReceipt;
    const delivery = new URL(`/api/v1/workspaces/${fixture.workspace_id}/conversations/${initial}/customer_reply_delivery`, address);
    await expect.poll(async () => {
      const response = await request.get(delivery.href, { headers: agentAuth });
      return (await response.json()).status;
    }).toBe("excluded");
    expect(await receive(request, recipient, replySubject)).toHaveLength(0);
    await secondWidget.getByRole("button", { name: "고객 지원 대화 닫기" }).click();
    await second.close();

    await answer(agent, fixture, initial, "이전 상담의 두 번째 답변입니다.");
    const mail = await messageAt(request, recipient, replySubject);
    const link = emailLink(mail, "reply");
    await agent.getByTestId("resolve-conversation").click();
    await expect(agent.getByTestId("conversation-status")).toHaveText("종료");
    await first.getByRole("button", { name: "고객 지원 문의하기" }).click();
    await firstWidget.getByRole("button", { name: "새 문의", exact: true }).click();
    const newer = await sendFromWidget(first, firstWidget, "새 주문 문의입니다.");
    expect(newer).not.toBe(initial);

    const wrong = await wrongContext.newPage();
    await wrongContext.addCookies([{ name: "different_account", value: "1", url: site.url }]);
    await wrong.goto(link);
    await wrong.getByTestId("reply-return-support").click();
    await expect(wrong.frameLocator(inboxFrame).getByText("이 답변을 열 수 없어요.", { exact: false })).toBeVisible();
    await expect(wrong.frameLocator(inboxFrame).getByText("이전 상담의 두 번째 답변입니다.")).toHaveCount(0);

    const returning = await secondContext.newPage();
    await secondContext.addCookies([{ name: "delay_identity", value: "1", url: site.url }]);
    await returning.goto(link);
    await returning.getByTestId("reply-return-support").click();
    await expect(returning.locator(inboxFrame)).toHaveCount(0);
    await returning.getByRole("button", { name: "사이트 로그인", exact: true }).click();
    const returned = returning.frameLocator(inboxFrame);
    await expect(returned.getByText("이전 상담의 두 번째 답변입니다.")).toBeVisible();
    await expect(returned.getByText("새 주문 문의입니다.")).toHaveCount(0);
    await screenshot(returning, testInfo, "customer-reply-member-thread");
  } finally {
    await Promise.all([firstContext.close(), secondContext.close(), wrongContext.close()]);
    site.server.close();
  }
});
