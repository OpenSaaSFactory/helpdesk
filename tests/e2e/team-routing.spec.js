import { execFileSync } from "node:child_process";
import { readFile } from "node:fs/promises";
import { createServer } from "node:http";
import { fileURLToPath } from "node:url";
import { expect, test } from "@playwright/test";

const repository = fileURLToPath(new URL("../../", import.meta.url));
const address = new URL(process.env.HELPDESK_E2E_URL ?? "http://127.0.0.1:3001");
const project = process.env.HELPDESK_E2E_PROJECT;
const messagePath = "/api/v1/visitor/conversation/messages";
const days = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"];

async function fixture() {
  if (!["127.0.0.1", "localhost", "[::1]"].includes(address.hostname)) throw new Error("Use a disposable local installation.");

  const args = project ? ["-p", project] : [];
  const contents = await readFile(new URL("./seed.rb", import.meta.url), "utf8");
  const output = execFileSync("docker", ["compose", ...args, "exec", "-T", "backend", "bin/rails", "runner", "-"],
    { cwd: repository, input: contents, encoding: "utf8" });
  const prefix = "HELPDESK_E2E_SEED=";
  return JSON.parse(output.split("\n").find((line) => line.startsWith(prefix)).slice(prefix.length));
}

function responseFor(page, path, method) {
  return page.waitForResponse((event) => new URL(event.url()).pathname === path && event.request().method() === method);
}

function summary(page, label) {
  return page.locator("summary").and(page.getByText(label, { exact: true }));
}

async function signIn(page, email, password) {
  await page.goto(address.href);
  await page.getByTestId("agent-email").fill(email);
  await page.getByTestId("agent-password").fill(password);
  await page.getByTestId("agent-signin").click();
  await expect(page.getByTestId("agent-connection")).toHaveText("실시간 연결");
}

async function createTeam(owner, base, name, userId) {
  await summary(owner, "새 팀 만들기").click();
  await owner.getByTestId("routing-team-name-new").fill(name);
  await owner.getByTestId(`routing-team-new-member-${userId}`).check();
  const result = responseFor(owner, `${base}/teams`, "POST");
  await owner.getByTestId("routing-team-save-new").click();
  const response = await result;
  expect(response.status()).toBe(201);
  await expect(summary(owner, name)).toBeVisible();
  await summary(owner, "새 팀 만들기").click();
  return (await response.json()).team.id;
}

async function siteFor(inboxId) {
  const server = createServer((_request, response) => {
    response.setHeader("Content-Type", "text/html; charset=utf-8");
    response.end(`<!doctype html><html lang="ko"><meta charset="utf-8"><title>고객 지원</title>
      <h1>고객 지원</h1><script defer src="${address.origin}/widget/embed.js" data-inbox-id="${inboxId}"></script>`);
  });
  await new Promise((resolve, reject) => {
    server.once("error", reject);
    server.listen(0, "127.0.0.1", resolve);
  });
  return { server, url: `http://127.0.0.1:${server.address().port}` };
}

async function send(visitor, widget, body) {
  const sent = responseFor(visitor, messagePath, "POST");
  await widget.getByRole("textbox", { name: "메시지" }).fill(body);
  await widget.getByRole("button", { name: "보내기", exact: true }).click();
  const response = await sent;
  expect(response.status()).toBe(201);
  return (await response.json()).message.conversation_id;
}

async function capture(page, testInfo, name) {
  const path = testInfo.outputPath(`${name}.png`);
  await page.screenshot({ path, animations: "disabled" });
  await testInfo.attach(name, { path, contentType: "image/png" });
}

test("teams operate queues, snooze, after-hours intake, and automatic routing across browsers", async ({ browser }, testInfo) => {
  const data = await fixture();
  const site = await siteFor(data.inbox_id);
  const adminContext = await browser.newContext({ viewport: { width: 1320, height: 960 } });
  const teammateContext = await browser.newContext({ viewport: { width: 1320, height: 900 } });
  const visitorContext = await browser.newContext({ timezoneId: "Asia/Tokyo" });
  const base = `/api/v1/workspaces/${data.workspace_id}`;
  const routingPath = `${base}/inboxes/${data.inbox_id}/routing`;
  try {
    const owner = await adminContext.newPage();
    const teammate = await teammateContext.newPage();
    const visitor = await visitorContext.newPage();
    await Promise.all([signIn(owner, data.email, data.password), signIn(teammate, data.teammate_email, data.password)]);
    await owner.getByTestId("workspace-settings").click();
    const delivery = await createTeam(owner, base, "배송팀", data.teammate_id);
    const refund = await createTeam(owner, base, "환불팀", data.agent_id);
    await summary(owner, "Web 상담함 설정").click();
    await owner.getByTestId(`routing-default-team-${data.inbox_id}`).selectOption(delivery);
    await owner.getByTestId(`routing-hours-enabled-${data.inbox_id}`).check();
    await owner.getByTestId(`routing-hours-zone-${data.inbox_id}`).fill("UTC");
    const day = days[(new Date().getUTCDay() + 2) % days.length];
    await owner.getByTestId(`routing-hours-${data.inbox_id}-${day}-add`).click();
    const configured = responseFor(owner, routingPath, "PATCH");
    await owner.getByTestId(`routing-inbox-save-${data.inbox_id}`).click();
    expect((await configured).ok()).toBe(true);

    await visitor.goto(site.url);
    await visitor.getByRole("button", { name: "고객 지원 문의하기" }).click();
    const widget = visitor.frameLocator('iframe[title="Helpdesk 대화"]');
    const hours = widget.locator("[data-operating-hours]");
    await expect(hours).toContainText("지금은 운영시간이 아니에요.");
    await expect(hours).toContainText("다음 운영 시작");
    const conversationId = await send(visitor, widget, "배송 상태가 궁금합니다.");
    await expect(hours).toContainText("문의가 접수됐어요.");
    await capture(visitor, testInfo, "team-routing-after-hours");

    const conversationPath = `${base}/conversations/${conversationId}`;
    const teams = teammate.getByTestId("inbox-team-filter");
    const row = teammate.getByTestId(`conversation-${conversationId}`);
    await teams.selectOption(delivery);
    await expect(row).toBeVisible();
    await row.click();
    const assign = responseFor(teammate, conversationPath, "PATCH");
    await teammate.getByTestId("assignee-select").selectOption(data.teammate_id);
    expect((await assign).ok()).toBe(true);
    await teammate.getByTestId("inbox-scope-mine").click();
    await row.click();
    await teammate.getByTestId("conversation-snooze").click();
    await expect(teammate.getByTestId("snooze-local")).not.toHaveValue("");
    const snoozed = responseFor(teammate, conversationPath, "PATCH");
    await teammate.getByTestId("snooze-save").click();
    expect((await snoozed).ok()).toBe(true);
    await teammate.getByTestId("inbox-status-filter").selectOption("snoozed");
    await row.click();
    await expect(teammate.getByTestId("conversation-status")).toHaveText("보류");
    await expect(teammate.getByTestId("snoozed-until")).toBeVisible();
    await capture(teammate, testInfo, "team-routing-snoozed-queue");

    await visitor.reload();
    await visitor.getByRole("button", { name: "고객 지원 문의하기" }).click();
    await expect(widget.getByText("배송 상태가 궁금합니다.", { exact: true })).toBeVisible();
    expect(await send(visitor, widget, "배송지 확인도 부탁드립니다.")).toBe(conversationId);
    await expect(teammate.getByTestId("conversation-status")).toHaveText("진행 중");
    await expect(teammate.getByTestId("snoozed-until")).toHaveCount(0);
    const moved = responseFor(teammate, conversationPath, "PATCH");
    await teammate.getByTestId("conversation-team-select").selectOption(refund);
    const move = (await (await moved).json()).conversation;
    expect(move).toMatchObject({ id: conversationId, team_id: refund, assignee_id: null });

    await summary(owner, "환불팀").click();
    await owner.getByTestId(`routing-team-${refund}-auto`).check();
    const automatic = responseFor(owner, `${base}/teams/${refund}`, "PATCH");
    await owner.getByTestId(`routing-team-save-${refund}`).click();
    expect((await automatic).ok()).toBe(true);
    await summary(owner, "상담원별 자동 배정 처리 한도").click();
    await owner.getByTestId("routing-capacity-member").selectOption(data.agent_id);
    await owner.getByTestId("routing-capacity-value").fill("1");
    const adjusted = responseFor(owner, `${base}/routing_capacity/${data.agent_id}`, "PATCH");
    await owner.getByTestId("routing-capacity-save").click();
    expect((await adjusted).status()).toBe(204);
    await owner.getByTestId(`routing-hours-enabled-${data.inbox_id}`).uncheck();
    const reopened = responseFor(owner, routingPath, "PATCH");
    await owner.getByTestId(`routing-inbox-save-${data.inbox_id}`).click();
    expect((await reopened).ok()).toBe(true);
    await owner.getByRole("button", { name: "상담함", exact: true }).click();
    await owner.getByTestId(`conversation-${conversationId}`).click();
    await expect(owner.getByTestId("assignee-select")).toHaveValue(data.agent_id, { timeout: 15000 });
    await expect(owner.getByTestId("agent-message-list")).toContainText("시스템");
    await capture(owner, testInfo, "team-routing-auto-assigned");
  } finally {
    await Promise.all([adminContext.close(), teammateContext.close(), visitorContext.close()]);
    site.server.close();
  }
});
