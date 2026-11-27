import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { createServer } from "node:http";
import { fileURLToPath } from "node:url";
import { expect, test } from "@playwright/test";

const repository = fileURLToPath(new URL("../../", import.meta.url));
const address = new URL(process.env.HELPDESK_E2E_URL ?? "http://127.0.0.1:3001");
const seed = readFileSync(new URL("./seed.rb", import.meta.url), "utf8");

function setup() {
  if (!["127.0.0.1", "localhost", "[::1]"].includes(address.hostname)) {
    throw new Error("The browser smoke test requires a local development Compose project.");
  }

  const project = process.env.HELPDESK_E2E_PROJECT;
  const options = project ? ["-p", project] : [];
  const output = execFileSync("docker", [
    "compose", ...options, "exec", "-T", "backend", "bin/rails", "runner", "-",
  ], { cwd: repository, input: seed, encoding: "utf8" });
  const line = output.split("\n").find(value => value.startsWith("HELPDESK_E2E_SEED="));
  if (!line) throw new Error("The Compose backend did not return test fixture IDs.");
  return JSON.parse(line.slice("HELPDESK_E2E_SEED=".length));
}

async function fixtureSite(inboxId) {
  // Serve a real separate origin so the browser applies normal iframe policies.
  const server = createServer((_request, response) => {
    response.writeHead(200, { "Content-Type": "text/html; charset=utf-8" });
    response.end(`<!doctype html><html lang="ko"><meta charset="utf-8"><title>고객 테스트 사이트</title>
      <main><h1>고객 테스트 사이트</h1></main>
      <script defer src="${address.origin}/widget/embed.js" data-inbox-id="${inboxId}"></script></html>`);
  });
  await new Promise((resolve, reject) => {
    server.once("error", reject);
    server.listen(0, "127.0.0.1", resolve);
  });

  return { server, url: `http://127.0.0.1:${server.address().port}` };
}

function cableTraffic(page) {
  const received = [];
  page.on("websocket", socket => {
    if (new URL(socket.url()).pathname !== "/cable") return;
    socket.on("framereceived", ({ payload }) => {
      try {
        const frame = JSON.parse(payload.toString());
        if (frame.type === "confirm_subscription" || frame.message?.type === "message.created") {
          received.push(frame);
        }
      } catch {
        // Browser telemetry outside the channel protocol cannot confirm a delivery.
      }
    });
  });
  return received;
}

async function signInApi(request, email, password) {
  const response = await request.post(new URL("/api/v1/agent/sessions", address).href, {
    data: { email, password },
  });
  expect(response.status()).toBe(201);
  return { Authorization: `Bearer ${(await response.json()).token}` };
}

test("visitor and agent can exchange, assign, close, and recover a real conversation", async ({ page: consolePage, browser, request }) => {
  const state = setup();
  const customerSite = await fixtureSite(state.inbox_id);
  const visitorContext = await browser.newContext();
  try {
    await visitorContext.addInitScript(() => {
      if (window.self === window.top) return;
      Object.defineProperty(window, "localStorage", {
        get() { throw new DOMException("Third-party storage blocked for this test", "SecurityError"); },
      });
      const NativeWebSocket = window.WebSocket;
      window.WebSocket = class extends NativeWebSocket {
        constructor(url, protocols) {
          super(url, protocols);
          if (new URL(url).pathname === "/cable") window.helpdeskTestSocket = this;
        }
      };
    });
    const visitorPage = await visitorContext.newPage();
    const visitorCable = cableTraffic(visitorPage);
    const agentCable = cableTraffic(consolePage);
    const messagesUrl = new URL(
      `/api/v1/workspaces/${state.workspace_id}/conversations`, address,
    );

    await consolePage.goto(address.href);
    await consolePage.getByTestId("agent-email").fill(state.email);
    await consolePage.getByTestId("agent-password").fill(state.password);
    await consolePage.getByTestId("agent-signin").click();
    await expect(consolePage.getByTestId("agent-connection")).toHaveText("실시간 연결");
    await expect.poll(() => agentCable.some(frame => frame.type === "confirm_subscription")).toBe(true);

    await visitorPage.goto(customerSite.url);
    await visitorPage.getByRole("button", { name: "고객 지원 문의하기" }).click();
    const widget = visitorPage.frameLocator('iframe[title="Helpdesk 대화"]');
    const visitorDraft = widget.getByRole("textbox", { name: "메시지" });
    const visitorSend = widget.getByRole("button", { name: "보내기" });
    await expect.poll(() => visitorCable.some(frame => frame.type === "confirm_subscription")).toBe(true);

    await visitorDraft.fill("첫 브라우저 상담 요청");
    await visitorSend.click();
    await expect(widget.locator('[data-sender-type="visitor"]').getByText("첫 브라우저 상담 요청")).toBeVisible();

    const agentAuth = await signInApi(request, state.email, state.password);
    const list = await request.get(messagesUrl.href, { headers: agentAuth });
    expect(list.status()).toBe(200);
    const [{ id: conversationId }] = (await list.json()).conversations;
    await expect.poll(() => agentCable.some(frame => frame.message?.conversation_id === conversationId)).toBe(true);
    await expect.poll(() => visitorCable.some(frame => frame.message?.conversation_id === conversationId)).toBe(true);
    await consolePage.getByTestId(`conversation-${conversationId}`).click();
    await expect(consolePage.getByTestId("agent-message-list").getByText("첫 브라우저 상담 요청")).toBeVisible();
    const historyUrl = `${messagesUrl.href}/${conversationId}/messages`;

    const assignee = consolePage.getByTestId("assignee-select");
    await assignee.selectOption(state.agent_id);
    await expect(assignee).toHaveValue(state.agent_id);

    const replyBody = consolePage.getByTestId("reply-body");
    const replySend = consolePage.getByTestId("reply-send");
    const eventsBeforeReply = visitorCable.length;
    await replyBody.fill("상담원이 브라우저에서 보낸 답변");
    const postedReply = consolePage.waitForResponse(response =>
      response.url() === historyUrl && response.request().method() === "POST");
    await replySend.click();
    const replyResponse = await postedReply;
    expect(replyResponse.status()).toBe(201);
    await expect(widget.locator('[data-sender-type="agent"]').getByText("상담원이 브라우저에서 보낸 답변")).toBeVisible();
    await expect.poll(() => visitorCable.slice(eventsBeforeReply).some(
      frame => frame.message?.type === "message.created" && frame.message.conversation_id === conversationId,
    )).toBe(true);

    await consolePage.getByTestId("resolve-conversation").click();
    await expect(consolePage.getByTestId("conversation-status")).toHaveText("종료");
    await consolePage.getByTestId("reopen-conversation").click();
    await expect(consolePage.getByTestId("conversation-status")).toHaveText("진행 중");

    await visitorContext.setOffline(true);
    await widget.locator("body").evaluate(() => window.helpdeskTestSocket.close());
    const confirmedSockets = () => visitorCable.filter(frame => frame.type === "confirm_subscription").length;
    const previousConfirmations = confirmedSockets();
    await replyBody.fill("연결이 끊긴 동안 저장된 답변");
    await replySend.click();
    await expect(consolePage.getByTestId("agent-message-list").getByText("연결이 끊긴 동안 저장된 답변")).toBeVisible();
    await visitorContext.setOffline(false);
    await expect.poll(confirmedSockets).toBeGreaterThan(previousConfirmations);
    await expect(widget.locator('[data-sender-type="agent"]').getByText("연결이 끊긴 동안 저장된 답변")).toBeVisible();

    await visitorPage.reload();
    await visitorPage.getByRole("button", { name: "고객 지원 문의하기" }).click();
    await expect(widget.locator('[data-sender-type="visitor"]').getByText("첫 브라우저 상담 요청")).toBeVisible();
    await expect(widget.locator('[data-sender-type="agent"]').getByText("연결이 끊긴 동안 저장된 답변")).toBeVisible();

    const foreignAuth = await signInApi(request, state.other_email, state.password);
    expect((await request.get(historyUrl, { headers: foreignAuth })).status()).toBe(404);
    await expect.poll(async () => {
      const response = await request.get(messagesUrl.href, { headers: agentAuth });
      return (await response.json()).conversations.find(record => record.id === conversationId)?.assignee_id;
    }).toBe(state.agent_id);
  } finally {
    await visitorContext.close();
    customerSite.server.close();
  }
});
