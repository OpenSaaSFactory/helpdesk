import { execFileSync } from "node:child_process";
import { randomBytes } from "node:crypto";
import { createServer } from "node:http";
import { fileURLToPath } from "node:url";
import { expect, test } from "@playwright/test";

const setupToken = process.env.HELPDESK_E2E_SETUP_TOKEN;
const address = new URL(process.env.HELPDESK_E2E_URL ?? "http://127.0.0.1:3001");
const project = process.env.HELPDESK_E2E_PROJECT;

test.skip(!setupToken || !project, "Set a setup token and a fresh, dedicated Compose project.");

function localInstallation() {
  if (!["127.0.0.1", "localhost", "[::1]"].includes(address.hostname)) {
    throw new Error("The setup test requires a disposable local Compose installation.");
  }
}

async function customerSite(snippet) {
  const server = createServer((_request, response) => {
    response.writeHead(200, { "Content-Type": "text/html; charset=utf-8" });
    response.end(`<!doctype html><html lang="ko"><meta charset="utf-8"><title>고객 테스트 사이트</title>
      <main><h1>고객 테스트 사이트</h1></main>${snippet}</html>`);
  });
  await new Promise((resolve, reject) => {
    server.once("error", reject);
    server.listen(0, "127.0.0.1", resolve);
  });
  return { server, url: `http://127.0.0.1:${server.address().port}` };
}

test("fresh installation, copied invitation and widget code lead to the first agent reply", async ({ page: admin, browser, request }) => {
  localInstallation();
  const setupUrl = new URL("/api/v1/setup", address).href;
  const initial = await request.get(setupUrl);
  expect(initial.ok()).toBe(true);
  expect(await initial.json()).toEqual({ available: true });

  await admin.context().grantPermissions(["clipboard-read", "clipboard-write"], { origin: address.origin });
  const password = randomBytes(24).toString("hex");
  const workspaceName = "브라우저 초기 설정";
  const teamEmail = "invited@example.test";
  await admin.goto(address.href);
  await admin.getByTestId("setup-token").fill(setupToken);
  await admin.getByTestId("setup-workspace-name").fill(workspaceName);
  await admin.getByTestId("setup-email").fill("owner@example.test");
  await admin.getByTestId("setup-password").fill(password);
  const setupReply = admin.waitForResponse((response) => response.url() === setupUrl && response.request().method() === "POST");
  await admin.getByTestId("setup-submit").click();
  const setup = await setupReply;
  expect(setup.status()).toBe(201);
  const { workspace_id: workspaceId, inbox_id: defaultInboxId } = await setup.json();
  const afterSetup = await request.get(setupUrl);
  expect(await afterSetup.json()).toEqual({ available: false });
  await expect(admin.getByTestId(`widget-snippet-${defaultInboxId}`)).toBeVisible();

  const inboxPath = new URL(`/api/v1/workspaces/${workspaceId}/inboxes`, address).href;
  await admin.getByTestId("inbox-name").fill("설치 검증 상담함");
  const inboxReply = admin.waitForResponse((response) => response.url() === inboxPath && response.request().method() === "POST");
  await admin.getByTestId("create-inbox").click();
  const created = await inboxReply;
  expect(created.status()).toBe(201);
  const { inbox } = await created.json();
  const snippet = await admin.getByTestId(`widget-snippet-${inbox.id}`).inputValue();
  await admin.getByTestId(`copy-widget-${inbox.id}`).click();
  await expect.poll(() => admin.evaluate(() => navigator.clipboard.readText())).toBe(snippet);
  expect(snippet).toContain(`${address.origin}/widget/embed.js`);
  expect(snippet).toContain(`data-inbox-id="${inbox.id}"`);

  await admin.getByTestId("invite-email").fill(teamEmail);
  await admin.getByTestId("invite-role").selectOption("agent");
  await admin.getByTestId("issue-invitation").click();
  const link = await admin.getByTestId("invitation-link").inputValue();
  await admin.getByTestId("copy-invitation").click();
  await expect.poll(() => admin.evaluate(() => navigator.clipboard.readText())).toBe(link);
  const inviteUrl = new URL(link);
  expect(inviteUrl.origin).toBe(address.origin);
  expect(inviteUrl.pathname).toBe("/invite");
  expect(inviteUrl.search).toBe("");
  expect(inviteUrl.hash.length).toBeGreaterThan(32);

  const inviteeContext = await browser.newContext();
  const visitorContext = await browser.newContext();
  const site = await customerSite(snippet);
  try {
    const invitee = await inviteeContext.newPage();
    const inviteToken = inviteUrl.hash.slice(1);
    const requestedUrls = [];
    invitee.on("request", (pending) => requestedUrls.push(pending.url()));
    await invitee.goto(link);
    await expect(invitee.getByText(`${workspaceName}에 초대되었습니다.`, { exact: true })).toBeVisible();
    await invitee.getByTestId("invite-password").fill(randomBytes(24).toString("hex"));
    await invitee.getByTestId("accept-invitation").click();
    await expect(invitee.getByTestId("agent-connection")).toHaveText("실시간 연결");
    expect(requestedUrls.some((url) => url.includes(inviteToken))).toBe(false);
    await expect(invitee.getByTestId("workspace-settings")).toHaveCount(0);

    const visitor = await visitorContext.newPage();
    await visitor.goto(site.url);
    await visitor.getByRole("button", { name: "고객 지원 문의하기" }).click();
    const widget = visitor.frameLocator('iframe[title="Helpdesk 대화"]');
    const inquiry = "초대받은 상담원에게 문의를 보냅니다.";
    const reply = "첫 문의를 확인했습니다.";
    await widget.getByRole("textbox", { name: "메시지" }).fill(inquiry);
    await widget.getByRole("button", { name: "보내기" }).click();
    await invitee.getByTestId(/^conversation-[0-9a-f-]{36}$/).click();
    await expect(invitee.getByTestId("agent-message-list").getByText(inquiry)).toBeVisible();
    await invitee.getByTestId("reply-body").fill(reply);
    await invitee.getByTestId("reply-send").click();
    await expect(widget.locator('[data-sender-type="agent"]').getByText(reply)).toBeVisible();
  } finally {
    await inviteeContext.close();
    await visitorContext.close();
    site.server.close();
  }
});

test("an invitee with an existing account signs in and joins the invited workspace", async ({ page, request }) => {
  localInstallation();
  const seed = execFileSync("docker", ["compose", "-p", project, "exec", "-T", "backend", "bin/rails", "runner", "-"], {
    cwd: fileURLToPath(new URL("../../", import.meta.url)),
    encoding: "utf8",
    input: `
      suffix = SecureRandom.hex(6)
      owner_password = SecureRandom.hex(20)
      existing_password = SecureRandom.hex(4)
      existing_workspace = Workspace.create!(name: "기존 워크스페이스")
      target_workspace = Workspace.create!(name: "초대받은 워크스페이스")
      owner = User.create!(email: "owner-#{suffix}@example.test", password: owner_password)
      existing = User.create!(email: "existing-#{suffix}@example.test", password: existing_password)
      Membership.create!(workspace: target_workspace, user: owner, role: "admin")
      Membership.create!(workspace: existing_workspace, user: existing, role: "admin")
      puts({ owner: owner.email, owner_password: owner_password, existing: existing.email,
        existing_password: existing_password, target_id: target_workspace.id }.to_json)
    `,
  });
  const fixture = JSON.parse(seed.trim().split("\n").at(-1));
  const login = await request.post(new URL("/api/v1/agent/sessions", address).href, {
    data: { email: fixture.owner, password: fixture.owner_password },
  });
  expect(login.status()).toBe(201);
  const issue = await request.post(new URL(`/api/v1/workspaces/${fixture.target_id}/invitations`, address).href, {
    headers: { Authorization: `Bearer ${(await login.json()).token}` },
    data: { email: fixture.existing, role: "agent" },
  });
  expect(issue.status()).toBe(201);
  const { invitation_token: token } = await issue.json();
  await page.goto(new URL(`/invite#${randomBytes(32).toString("base64url")}`, address).href);
  await expect(page.getByRole("alert").filter({ hasText: "유효한 초대 링크" })).toBeVisible();
  await page.evaluate((invitation) => { window.location.hash = invitation; }, token);
  await expect(page.getByText("초대받은 워크스페이스에 초대되었습니다.", { exact: true })).toBeVisible();
  await page.getByTestId("invite-password").fill(fixture.existing_password);
  await page.getByTestId("accept-invitation").click();
  await expect(page.getByTestId("workspace-select")).toHaveValue(fixture.target_id);
  await expect(page.getByTestId("agent-connection")).toHaveText("실시간 연결");
  await expect(page.getByTestId("workspace-settings")).toHaveCount(0);
});
