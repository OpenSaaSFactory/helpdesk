import { execFileSync } from "node:child_process";
import { createHmac } from "node:crypto";
import { readFileSync } from "node:fs";
import { createServer } from "node:http";
import { fileURLToPath } from "node:url";
import { expect, test } from "@playwright/test";

const repository = fileURLToPath(new URL("../../", import.meta.url));
const address = new URL(process.env.HELPDESK_E2E_URL ?? "http://127.0.0.1:3001");
const project = process.env.HELPDESK_E2E_PROJECT;
const seed = readFileSync(new URL("./seed.rb", import.meta.url), "utf8");

test.skip(!process.env.HELPDESK_E2E_IDENTITY || !project, "Use a disposable Compose project with a configured SECRET_KEY_BASE.");

function setup() {
  if (!["127.0.0.1", "localhost", "[::1]"].includes(address.hostname)) {
    throw new Error("This test requires a disposable local Compose installation.");
  }
  const output = execFileSync("docker", [
    "compose", "-p", project, "exec", "-T", "backend", "bin/rails", "runner", "-",
  ], { cwd: repository, input: seed, encoding: "utf8" });
  const fixture = output.split("\n").find(line => line.startsWith("HELPDESK_E2E_SEED="));
  return JSON.parse(fixture.slice("HELPDESK_E2E_SEED=".length));
}

async function memberSite(inboxId, sourceId, signingKey) {
  const server = createServer((request, response) => {
    const visitor = /(?:^|; )demo_member=bob(?:;|$)/.test(request.headers.cookie ?? "") ? "bob" : "alice";
    if (request.url === "/switch-account" && request.method === "POST") {
      response.writeHead(204, { "Set-Cookie": "demo_member=bob; Path=/; HttpOnly; SameSite=Strict" });
      return response.end();
    }
    if (request.url === "/identity") {
      const now = Math.floor(Date.now() / 1000);
      const profile = visitor === "alice" ? { name: "이서윤", email: "member@example.test" } : { name: "김하나" };
      const unsigned = [
        { alg: "HS256", typ: "JWT" },
        { iss: sourceId, aud: inboxId, sub: visitor, iat: now, exp: now + 120, profile },
      ].map(item => Buffer.from(JSON.stringify(item)).toString("base64url")).join(".");
      const signature = createHmac("sha256", signingKey).update(unsigned).digest("base64url");
      response.writeHead(200, { "Content-Type": "application/json", "Cache-Control": "no-store" });
      return response.end(JSON.stringify({ identity_token: `${unsigned}.${signature}` }));
    }
    response.writeHead(200, { "Content-Type": "text/html; charset=utf-8" });
    response.end(`<!doctype html><html lang="ko"><meta charset="utf-8"><title>회원 지원</title>
      <main><h1>회원 지원</h1><button id="switch">다른 회원으로 전환</button></main>
      <script>
        const getProof = async () => (await (await fetch('/identity')).json()).identity_token;
        window.addEventListener('helpdesk:ready', (event) => {
          const id = event.detail.inboxId;
          window.HelpdeskWidget.identify(id, getProof);
          document.querySelector('#switch').onclick = async () => {
            window.HelpdeskWidget.clearIdentity(id);
            await fetch('/switch-account', { method: 'POST' });
            window.HelpdeskWidget.identify(id, getProof);
          };
        });
      </script>
      <script defer src="${address.origin}/widget/embed.js" data-inbox-id="${inboxId}"></script></html>`);
  });
  await new Promise((resolve, reject) => {
    server.once("error", reject);
    server.listen(0, "127.0.0.1", resolve);
  });
  return { server, url: `http://127.0.0.1:${server.address().port}` };
}

function observeCable(page) {
  const events = [];
  page.on("websocket", socket => {
    if (new URL(socket.url()).pathname !== "/cable") return;
    socket.on("framereceived", ({ payload }) => {
      try { events.push(JSON.parse(payload.toString())); } catch {}
    });
  });
  return events;
}

test("two verified browsers share a conversation and agents can open the customer's earlier thread", async ({ page: agent, browser, request }) => {
  const fixture = setup();
  await agent.setViewportSize({ width: 1440, height: 900 });
  const workspace = `/api/v1/workspaces/${fixture.workspace_id}`;
  await agent.goto(address.href);
  await agent.getByTestId("agent-email").fill(fixture.email);
  await agent.getByTestId("agent-password").fill(fixture.password);
  await agent.getByTestId("agent-signin").click();
  await agent.getByTestId("workspace-settings").click();
  await agent.getByTestId("identity-source-name").fill("회원 사이트");
  const sourceResponse = agent.waitForResponse(response =>
    new URL(response.url()).pathname === `${workspace}/identity_sources` && response.request().method() === "POST");
  await agent.getByTestId("identity-source-create").click();
  const creation = await sourceResponse;
  expect(creation.status()).toBe(201);
  const { identity_source: source, signing_key: key } = await creation.json();
  await expect(agent.getByTestId("identity-signing-key")).toBeVisible();
  const bindingResponse = agent.waitForResponse(response =>
    new URL(response.url()).pathname === `${workspace}/inboxes/${fixture.inbox_id}/identity_source` &&
    response.request().method() === "PATCH");
  await agent.getByTestId(`inbox-identity-source-${fixture.inbox_id}`).selectOption(source.id);
  expect((await bindingResponse).status()).toBe(200);
  await agent.getByRole("button", { name: "상담함", exact: true }).click();

  const site = await memberSite(fixture.inbox_id, source.id, key);
  const firstContext = await browser.newContext();
  const secondContext = await browser.newContext();
  const iframe = 'iframe[title="Helpdesk 대화"]';
  const memberPath = `/api/v1/inboxes/${fixture.inbox_id}/member_sessions`;
  const messagesPath = "/api/v1/visitor/conversation/messages";
  const responseFor = (page, path, method = "POST") => page.waitForResponse(response =>
    new URL(response.url()).pathname === path && response.request().method() === method);
  try {
    const first = await firstContext.newPage();
    const second = await secondContext.newPage();
    const secondCable = observeCable(second);
    const firstWidget = first.frameLocator(iframe);
    const secondWidget = second.frameLocator(iframe);

    await first.goto(site.url);
    const firstIssue = responseFor(first, memberPath);
    await first.getByRole("button", { name: "고객 지원 문의하기" }).click();
    const firstSession = await (await firstIssue).json();
    await second.goto(site.url);
    const secondIssue = responseFor(second, memberPath);
    await second.getByRole("button", { name: "고객 지원 문의하기" }).click();
    const secondSession = await (await secondIssue).json();
    expect(firstSession.contact_id).toBe(secondSession.contact_id);
    await expect.poll(() => secondCable.some(event => event.type === "confirm_subscription")).toBe(true);
    expect(await first.evaluate(() => Object.keys(localStorage).some(key => key.startsWith("opensaasfactory.helpdesk:")))).toBe(false);

    const firstPost = responseFor(first, messagesPath);
    await firstWidget.getByRole("textbox", { name: "메시지" }).fill("지난 주문에 대해 문의합니다.");
    await firstWidget.getByRole("button", { name: "보내기" }).click();
    const initial = await firstPost;
    expect(initial.status()).toBe(201);
    const originalId = (await initial.json()).message.conversation_id;
    await expect.poll(() => secondCable.some(event => event.message?.conversation_id === originalId)).toBe(true);
    await expect(secondWidget.getByText("지난 주문에 대해 문의합니다.", { exact: true })).toBeVisible();
    await agent.getByTestId(`conversation-${originalId}`).click();
    await expect(agent.getByTestId("customer-profile").getByText("이서윤", { exact: true })).toBeVisible();
    await agent.getByTestId("reply-body").fill("첫 문의를 확인했습니다.");
    await agent.getByTestId("reply-send").click();
    await expect(firstWidget.getByText("첫 문의를 확인했습니다.", { exact: true })).toBeVisible();
    await expect(secondWidget.getByText("첫 문의를 확인했습니다.", { exact: true })).toBeVisible();

    await agent.getByTestId("resolve-conversation").click();
    await expect(agent.getByTestId("conversation-status")).toHaveText("종료");
    const nextReply = responseFor(second, "/api/v1/visitor/conversations");
    await secondWidget.getByRole("button", { name: "새 문의", exact: true }).click();
    const successor = await nextReply;
    expect(successor.status()).toBe(200);
    const newId = (await successor.json()).conversation.id;
    expect(newId).not.toBe(originalId);
    await secondWidget.getByRole("textbox", { name: "메시지" }).fill("새 주문도 확인 부탁드려요.");
    await secondWidget.getByRole("button", { name: "보내기" }).click();
    await agent.getByTestId(`conversation-${newId}`).click();
    await expect(agent.getByTestId("agent-message-list").getByText("새 주문도 확인 부탁드려요.")).toBeVisible();
    await agent.getByTestId(`customer-history-${originalId}`).click();
    await expect(agent.getByTestId("agent-message-list").getByText("첫 문의를 확인했습니다.")).toBeVisible();

    const newAccount = responseFor(first, memberPath);
    await first.getByRole("button", { name: "다른 회원으로 전환" }).click();
    const changed = await (await newAccount).json();
    expect(changed.contact_id).not.toBe(firstSession.contact_id);
    await expect(firstWidget.getByText("지난 주문에 대해 문의합니다.", { exact: true })).toHaveCount(0);
    await expect.poll(async () => (await request.get(new URL(messagesPath, address).href, {
      headers: { Authorization: `Bearer ${firstSession.token}` },
    })).status()).toBe(401);
    expect((await request.get(new URL(`${messagesPath}?conversation_id=${originalId}`, address).href, {
      headers: { Authorization: `Bearer ${changed.token}` },
    })).status()).toBe(404);
  } finally {
    await firstContext.close();
    await secondContext.close();
    site.server.close();
  }
});
