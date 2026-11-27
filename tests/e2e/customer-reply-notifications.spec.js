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
