import { execFileSync } from "node:child_process";
import { mkdtemp, readFile, rm } from "node:fs/promises";
import { createServer } from "node:http";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium, expect, test } from "@playwright/test";

const repository = fileURLToPath(new URL("../../", import.meta.url));
const address = new URL(process.env.HELPDESK_E2E_URL ?? "http://127.0.0.1:3001");
const project = process.env.HELPDESK_E2E_PROJECT;
const visitorMessages = "/api/v1/visitor/conversation/messages";

async function seedWorkspace({ paginate = false } = {}) {
  if (!["127.0.0.1", "localhost", "[::1]"].includes(address.hostname)) {
    throw new Error("Use a disposable local development Compose installation.");
  }
  const seed = await readFile(new URL("./seed.rb", import.meta.url), "utf8");
  const options = project ? ["-p", project] : [];
  const output = execFileSync("docker", [
    "compose", ...options, "exec", "-T", "-e", `HELPDESK_E2E_QUEUE=${Number(paginate)}`,
    "backend", "bin/rails", "runner", "-",
  ], { cwd: repository, input: seed, encoding: "utf8" });
  const line = output.split("\n").find(value => value.startsWith("HELPDESK_E2E_SEED="));
  return JSON.parse(line.slice("HELPDESK_E2E_SEED=".length));
}

async function visitorSite(inboxId) {
  const server = createServer((_request, response) => {
    response.writeHead(200, { "Content-Type": "text/html; charset=utf-8" });
    response.end(`<!doctype html><html lang="ko"><meta charset="utf-8"><title>고객 지원</title>
      <main><h1>고객 지원</h1></main>
      <script defer src="${address.origin}/widget/embed.js" data-inbox-id="${inboxId}"></script></html>`);
  });
  await new Promise((resolve, reject) => {
    server.once("error", reject);
    server.listen(0, "127.0.0.1", resolve);
  });
  return { server, url: `http://127.0.0.1:${server.address().port}` };
}

function responseFor(page, path, method) {
  return page.waitForResponse(response =>
    new URL(response.url()).pathname === path && response.request().method() === method);
}

async function signIn(page, email, password, url = address.href) {
  if (url) await page.goto(url);
  await page.getByTestId("agent-email").fill(email);
  await page.getByTestId("agent-password").fill(password);
  const signedIn = responseFor(page, "/api/v1/agent/sessions", "POST");
  await page.getByTestId("agent-signin").click();
  const response = await signedIn;
  expect(response.status()).toBe(201);
  await expect(page.getByTestId("agent-connection")).toHaveText("실시간 연결");
  return { Authorization: `Bearer ${(await response.json()).token}` };
}

async function openWidget(visitor, url) {
  await visitor.goto(url);
  await visitor.getByRole("button", { name: "고객 지원 문의하기" }).click();
  return visitor.frameLocator('iframe[title="Helpdesk 대화"]');
}

async function sendMessage(visitor, widget, text) {
  const posted = responseFor(visitor, visitorMessages, "POST");
  await widget.getByRole("textbox", { name: "메시지" }).fill(text);
  await widget.getByRole("button", { name: "보내기" }).click();
  const response = await posted;
  expect(response.status()).toBe(201);
  return (await response.json()).message;
}

async function capture(page, testInfo, name) {
  const path = testInfo.outputPath(`${name}.png`);
  await page.screenshot({ path, animations: "disabled" });
  await testInfo.attach(name, { path, contentType: "image/png" });
}

test("personal unread state, queue changes, and alert history are shared across the right browsers", async ({ browser, request }, testInfo) => {
  const fixture = await seedWorkspace();
  const site = await visitorSite(fixture.inbox_id);
  const agentContext = await browser.newContext({ viewport: { width: 1440, height: 900 } });
  const teammateContext = await browser.newContext({ viewport: { width: 1440, height: 900 } });
  const visitorContext = await browser.newContext();
  const workspacePath = `/api/v1/workspaces/${fixture.workspace_id}`;
  const notificationUrl = new URL(`${workspacePath}/notifications`, address).href;
  try {
    const agent = await agentContext.newPage();
    const teammate = await teammateContext.newPage();
    const visitor = await visitorContext.newPage();
    const agentAuth = await signIn(agent, fixture.email, fixture.password);
    const teammateAuth = await signIn(teammate, fixture.teammate_email, fixture.password);
    const widget = await openWidget(visitor, site.url);

    for (const page of [agent, teammate]) {
      await page.getByTestId("inbox-scope-unassigned").click();
      await page.getByTestId("inbox-unread-filter").click();
    }
    const message = await sendMessage(visitor, widget, "배송 일정을 확인하고 싶어요.");
    const row = `conversation-${message.conversation_id}`;
    const badge = `conversation-unread-${message.conversation_id}`;
    const detailUrl = new URL(`${workspacePath}/conversations/${message.conversation_id}`, address).href;
    for (const page of [agent, teammate]) {
      await expect(page.getByTestId(badge)).toHaveText("1");
      await expect(page.getByTestId("inbox-unread-count")).toHaveText("1");
      await expect(page.getByTestId("agent-notification-count")).toHaveText("1");
    }
    await capture(agent, testInfo, "01-unassigned-unread");

    const newAlertResult = await request.get(notificationUrl, { headers: teammateAuth });
    expect(newAlertResult.ok()).toBe(true);
    const { notifications: [newAlert] } = await newAlertResult.json();
    expect(newAlert).toMatchObject({
      type: "conversation_started", conversation_id: message.conversation_id, read_at: null,
    });
    await teammate.getByTestId("agent-notifications").click();
    await teammate.getByTestId(`notification-mark-read-${newAlert.id}`).click();
    await expect.poll(async () => {
      const response = await request.get(`${notificationUrl}/${newAlert.id}`, { headers: teammateAuth });
      return (await response.json()).notification.read_at !== null;
    }).toBe(true);
    expect((await (await request.get(detailUrl, { headers: teammateAuth })).json()).conversation.unread_count).toBe(1);
    expect((await request.get(`${notificationUrl}/${newAlert.id}`, { headers: agentAuth })).status()).toBe(404);

    await agent.bringToFront();
    let releaseRead;
    const heldRead = new Promise(resolve => { releaseRead = resolve; });
    let interceptRead;
    const readingFirstMessage = new Promise(resolve => { interceptRead = resolve; });
    await agent.route(`${detailUrl}/read`, async route => {
      interceptRead(route.request().postDataJSON().message_id);
      await heldRead;
      await route.continue();
    }, { times: 1 });
    await agent.getByTestId(row).click();
    expect(await readingFirstMessage).toBe(message.id);
    try {
      const followUp = await sendMessage(visitor, widget, "금요일 전까지 받을 수 있을까요?");
      await expect.poll(async () =>
        (await (await request.get(detailUrl, { headers: teammateAuth })).json()).conversation.unread_count).toBe(2);

      const secondTab = await agentContext.newPage();
      await signIn(secondTab, fixture.email, fixture.password);
      await secondTab.bringToFront();
      const advanced = responseFor(secondTab, new URL(`${detailUrl}/read`).pathname, "PATCH");
      await secondTab.getByTestId(row).click();
      const advanceResponse = await advanced;
      expect(await advanceResponse.json()).toMatchObject({ last_read_message_id: followUp.id, unread_count: 0 });
      const delayed = responseFor(agent, new URL(`${detailUrl}/read`).pathname, "PATCH");
      releaseRead();
      expect(await (await delayed).json()).toMatchObject({ last_read_message_id: followUp.id, unread_count: 0 });
      await expect(agent.getByTestId(row)).toHaveCount(0);
      await secondTab.close();
    } finally {
      releaseRead();
    }

    await agent.bringToFront();
    await agent.getByTestId("inbox-unread-filter").click();
    await agent.getByTestId(row).click();
    await expect(agent.getByTestId("agent-message-list").getByText("금요일 전까지 받을 수 있을까요?")).toBeVisible();
    await agent.getByTestId("assignee-select").selectOption(fixture.teammate_id);
    await expect(agent.getByTestId(row)).toHaveCount(0);
    await teammate.getByTestId("agent-notifications").click();
    await expect(teammate.getByTestId("agent-notification-list").getByText("담당 상담 배정", { exact: true })).toBeVisible();
    const { notifications } = await (await request.get(notificationUrl, { headers: teammateAuth })).json();
    const assignment = notifications.find(notification => notification.type === "conversation_assigned");
    expect(notifications.map(notification => notification.type)).toEqual(["conversation_assigned", "conversation_started"]);
    await teammate.reload();
    await teammate.getByTestId("agent-notifications").click();
    await expect(teammate.getByTestId(`agent-notification-${assignment.id}`)).toBeVisible();
    await capture(teammate, testInfo, "02-personal-alert-inbox");
    await teammate.getByTestId(`agent-notification-${assignment.id}`).click();
    await expect(teammate.getByTestId("agent-message-list").getByText("금요일 전까지 받을 수 있을까요?")).toBeVisible();
    await teammate.getByTestId("inbox-scope-mine").click();
    await expect(teammate.getByTestId(row)).toBeVisible();
    await capture(teammate, testInfo, "03-assigned-conversation");
  } finally {
    await Promise.all([agentContext.close(), teammateContext.close(), visitorContext.close()]);
    site.server.close();
  }
});

test("the unassigned queue can page after another agent moves the old cursor row", async ({ browser }) => {
  const fixture = await seedWorkspace({ paginate: true });
  const readerContext = await browser.newContext();
  const teammateContext = await browser.newContext();
  try {
    const reader = await readerContext.newPage();
    const teammate = await teammateContext.newPage();
    await signIn(reader, fixture.email, fixture.password);
    await signIn(teammate, fixture.teammate_email, fixture.password);
    const listRows = reader.locator("button.conversation-item");
    await reader.getByTestId("inbox-scope-unassigned").click();
    await teammate.getByTestId("inbox-scope-unassigned").click();
    await expect(listRows).toHaveCount(30);
    const anchor = await listRows.last().getAttribute("data-testid");
    const cursorRequest = /\/conversations\?[^#]*\bcursor=/;
    let notifyRequested;
    const requested = new Promise(resolve => { notifyRequested = resolve; });
    let allowResponse;
    const waitForAssignment = new Promise(resolve => { allowResponse = resolve; });
    await reader.route(cursorRequest, async route => {
      notifyRequested();
      await waitForAssignment;
      await route.continue().catch(() => {});
    }, { times: 1 });
    try {
      await reader.getByTestId("inbox-load-more").click();
      await requested;
      await teammate.getByTestId(anchor).click();
      await teammate.getByTestId("assignee-select").selectOption(fixture.teammate_id);
      await expect(reader.getByTestId(anchor)).toHaveCount(0);
    } finally {
      allowResponse();
    }
    await reader.getByTestId("inbox-load-more").click();
    await expect(listRows).toHaveCount(31);
    const loadedIds = await listRows.evaluateAll(rows => rows.map(row => row.dataset.testid));
    expect(new Set(loadedIds).size).toBe(31);
    expect(loadedIds).not.toContain(anchor);
  } finally {
    await Promise.all([readerContext.close(), teammateContext.close()]);
  }
});

test("Chrome receives provider push with no console tab open and the link restores the conversation", async ({ browser }, testInfo) => {
  test.skip(!process.env.HELPDESK_E2E_WEB_PUSH, "Requires a disposable installation with VAPID configured and Google Chrome.");
  test.setTimeout(150000);
  const fixture = await seedWorkspace();
  const site = await visitorSite(fixture.inbox_id);
  const profile = await mkdtemp(join(tmpdir(), "helpdesk-e2e-push-"));
  const visitorContext = await browser.newContext();
  let context;
  try {
    context = await chromium.launchPersistentContext(profile, {
      channel: "chrome",
      headless: !process.env.HELPDESK_E2E_WEB_PUSH_HEADED,
      ignoreDefaultArgs: ["--disable-background-networking", "--disable-component-update", "--no-service-autorun"],
      viewport: { width: 1440, height: 900 },
    });
    await context.grantPermissions(["notifications"], { origin: address.origin });
    const consolePage = context.pages()[0];
    await signIn(consolePage, fixture.email, fixture.password);
    await consolePage.getByTestId("agent-notifications").click();
    const registered = responseFor(consolePage, "/api/v1/agent/web_push/subscriptions", "POST");
    await consolePage.getByTestId("agent-enable-push").click();
    const registrationResponse = await registered;
    expect(registrationResponse.ok()).toBe(true);
    const { id: subscriptionId } = await registrationResponse.json();
    await expect(consolePage.getByTestId("agent-disable-push")).toBeVisible();
    const neutralPage = await context.newPage();
    const healthPage = new URL("/up", address).href;
    await neutralPage.goto(healthPage);
    const cdp = await context.newCDPSession(neutralPage);
    const backgroundEvents = [];
    cdp.on("BackgroundService.backgroundServiceEventReceived", ({ backgroundServiceEvent }) => {
      if (new URL(backgroundServiceEvent.origin).origin === address.origin) {
        backgroundEvents.push(backgroundServiceEvent);
      }
    });
    for (const service of ["pushMessaging", "notifications"]) {
      await cdp.send("BackgroundService.startObserving", { service });
      await cdp.send("BackgroundService.setRecording", { service, shouldRecord: true });
    }
    const diagnostics = await context.newPage();
    await diagnostics.goto("chrome://gcm-internals/");
    const connection = diagnostics.getByText("Connection State", { exact: true }).locator("..").locator("td").last();
    await expect(connection).toHaveText("CONNECTED", { timeout: 20000 });
    await consolePage.close();
    const visitor = await visitorContext.newPage();
    const widget = await openWidget(visitor, site.url);
    const message = await sendMessage(visitor, widget, "콘솔을 닫은 동안 도착한 새 문의");
    expect(context.pages().map(page => page.url())).toEqual([healthPage, "chrome://gcm-internals/"]);

    const displayed = () => backgroundEvents.find(event => event.eventName === "Notification displayed");
    try {
      await expect.poll(displayed, { timeout: 45000 }).toBeDefined();
    } finally {
      const receipt = {
        events: backgroundEvents.map(event => event.eventName),
        providerMessages: await diagnostics.locator("#receive-info tr").count(),
        decryptionFailures: await diagnostics.locator("#decryption-failure-info tr").count(),
      };
      await testInfo.attach("chrome-background-events", { body: JSON.stringify(receipt), contentType: "application/json" });
    }
    expect(backgroundEvents.map(event => event.eventName)).toContain("Push message received");
    const { instanceId: tag, eventMetadata } = displayed();
    const copy = Object.fromEntries(eventMetadata.map(({ key, value }) => [key, value]));
    expect(copy).toMatchObject({ Title: "Helpdesk 상담 알림", Body: "새 활동을 확인하세요." });
    expect(tag).toMatch(/^helpdesk-agent-[a-f0-9-]{36}$/);
    const notificationId = tag.slice("helpdesk-agent-".length);
    const link = new URL(`/?notification=${notificationId}&workspace=${fixture.workspace_id}`, address);
    let destination = neutralPage;
    if (process.env.HELPDESK_E2E_WEB_PUSH_NATIVE_CLICK) {
      console.log("Click the Helpdesk system notification to open the console.");
      destination = await context.waitForEvent("page", { timeout: 75000 });
      await expect(destination).toHaveURL(link.href);
      await signIn(destination, fixture.email, fixture.password, null);
    } else {
      const serviceWorker = context.serviceWorkers().find(worker => new URL(worker.url()).pathname === "/helpdesk-agent-push.js");
      expect(serviceWorker).toBeDefined();
      const openedUrl = await serviceWorker.evaluate(async (data) => {
        // The browser only lets a trusted OS click open a window. Capture the
        // destination the worker requests in the automated click path.
        const openWindow = self.clients.openWindow;
        let navigation, requestedUrl;
        self.clients.openWindow = async url => {
          requestedUrl = url;
          return null;
        };
        const click = new Event("notificationclick");
        Object.assign(click, { notification: { data, close() {} }, waitUntil: promise => { navigation = promise; } });
        try {
          self.dispatchEvent(click);
          await navigation;
          return requestedUrl;
        } finally {
          self.clients.openWindow = openWindow;
        }
      }, { notification_id: notificationId, workspace_id: fixture.workspace_id });
      expect(openedUrl).toBe(link.href);
      await signIn(destination, fixture.email, fixture.password, openedUrl);
    }
    await expect(destination.getByTestId("agent-message-list").getByText(message.body, { exact: true })).toBeVisible();
    await capture(destination, testInfo, "04-push-destination");
    await destination.getByTestId("agent-notifications").click();
    await expect(destination.getByTestId("agent-disable-push")).toBeVisible();
    const revoked = responseFor(destination, `/api/v1/agent/web_push/subscriptions/${subscriptionId}`, "DELETE");
    await destination.getByRole("button", { name: "로그아웃" }).click();
    expect((await revoked).status()).toBe(204);
    await expect(destination.getByTestId("agent-signin")).toBeVisible();
  } finally {
    await context?.close();
    await visitorContext.close();
    site.server.close();
    await rm(profile, { recursive: true, force: true });
  }
});
