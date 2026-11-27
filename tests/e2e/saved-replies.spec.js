import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { createServer } from "node:http";
import { fileURLToPath } from "node:url";
import { expect, test } from "@playwright/test";

const directory = fileURLToPath(new URL("../../", import.meta.url));
const origin = new URL(process.env.HELPDESK_E2E_URL ?? "http://127.0.0.1:3001");
const seed = readFileSync(new URL("./seed.rb", import.meta.url), "utf8");
const marker = "HELPDESK_E2E_SAVED_REPLY=";

function fixture(withSourceConversation = false) {
  if (!["127.0.0.1", "localhost", "[::1]"].includes(origin.hostname)) {
    throw new Error("Use a disposable local Helpdesk installation.");
  }

  const sourceConversation = withSourceConversation ? [
    'source_contact = Contact.create!(workspace_id: data.fetch(:workspace_id), name: "배송 고객")',
    "source_conversation = Conversation.create!(workspace_id: data.fetch(:workspace_id), inbox_id: data.fetch(:inbox_id), contact: source_contact)",
    "data[:source_conversation_id] = source_conversation.id",
  ] : [];
  const commands = [
    seed,
    "Membership.create!(workspace_id: data.fetch(:other_workspace_id), user_id: data.fetch(:teammate_id), role: :agent)",
    'other_inbox = Inbox.create!(workspace_id: data.fetch(:other_workspace_id), name: "Outside web")',
    'contact = Contact.create!(workspace_id: other_inbox.workspace_id, name: "다른 워크스페이스 고객")',
    "other_conversation = Conversation.create!(workspace_id: other_inbox.workspace_id, inbox: other_inbox, contact: contact)",
    ...sourceConversation,
    `puts "${marker}#{data.merge(other_conversation_id: other_conversation.id).to_json}"`,
  ].join("\n");
  const project = process.env.HELPDESK_E2E_PROJECT;
  const output = execFileSync("docker", [
    "compose", ...(project ? ["-p", project] : []), "exec", "-T", "backend", "bin/rails", "runner", "-",
  ], { cwd: directory, input: commands, encoding: "utf8" });
  const fixture = output.split("\n").find((line) => line.startsWith(marker));
  if (!fixture) throw new Error("The local fixture could not be loaded.");
  return JSON.parse(fixture.slice(marker.length));
}

async function signIn(page, email, password, workspaceId) {
  await page.goto(origin.href);
  await page.getByTestId("agent-email").fill(email);
  await page.getByTestId("agent-password").fill(password);
  await page.getByTestId("agent-signin").click();
  await expect(page.getByTestId("agent-connection")).toHaveText("실시간 연결");
  const workspace = page.getByTestId("workspace-select");
  await workspace.selectOption(workspaceId);
  await expect(workspace).toHaveValue(workspaceId);
  await expect(page.getByTestId("agent-connection")).toHaveText("실시간 연결");
}

async function customerSite(inboxId) {
  const host = createServer((_request, response) => {
    response.writeHead(200, { "Content-Type": "text/html; charset=utf-8" });
    response.end(`<!doctype html><html lang="ko"><title>배송 문의</title>
      <script defer src="${origin.origin}/widget/embed.js" data-inbox-id="${inboxId}"></script></html>`);
  });
  await new Promise((resolve, reject) => {
    host.once("error", reject);
    host.listen(0, "127.0.0.1", resolve);
  });
  return host;
}

async function addSavedReply(owner, title, code, body) {
  await owner.getByTestId("saved-reply-name").fill(title);
  await owner.getByTestId("saved-reply-shortcut").fill(code);
  await owner.getByTestId("saved-reply-template").fill(body);
  await owner.getByTestId("saved-reply-save").click();
  const row = owner.getByTestId(`saved-reply-managed-${code.toLowerCase()}`);
  await expect(row).toContainText(title);
  return row;
}

async function screenshot(page, name, info) {
  const file = info.outputPath(`${name}.png`);
  await page.screenshot({ path: file, animations: "disabled" });
  await info.attach(name, { path: file, contentType: "image/png" });
}

test("saved replies are managed by admins and inserted as editable drafts by agents", async ({ page: owner, browser }, testInfo) => {
  const state = fixture();
  const support = await customerSite(state.inbox_id);
  const agentContext = await browser.newContext({ viewport: { width: 1280, height: 850 } });
  const customerContext = await browser.newContext();
  const template = "주문 내역에서 배송 현황을 확인해 주세요.";
  try {
    await signIn(owner, state.email, state.password, state.workspace_id);
    await owner.getByTestId("workspace-settings").click();
    const record = await addSavedReply(owner, "배송 조회 안내", "Delivery", template);
    await record.scrollIntoViewIfNeeded();
    await screenshot(owner, "saved-reply-management", testInfo);

    const agent = await agentContext.newPage();
    await signIn(agent, state.teammate_email, state.password, state.workspace_id);
    const customer = await customerContext.newPage();
    await customer.goto(`http://127.0.0.1:${support.address().port}/`);
    await customer.getByRole("button", { name: "고객 지원 문의하기" }).click();
    const widget = customer.frameLocator('iframe[title="Helpdesk 대화"]');
    await widget.getByRole("textbox", { name: "메시지" }).fill("배송이 시작됐나요?");
    await widget.getByRole("button", { name: "보내기" }).click();
    await agent.getByTestId(/^conversation-[0-9a-f-]{36}$/).click();
    await expect(agent.getByTestId("agent-message-list").getByText("배송이 시작됐나요?")).toBeVisible();

    const draft = agent.getByTestId("reply-body");
    const openPicker = agent.getByTestId("saved-reply-picker");
    const results = agent.getByTestId("saved-reply-results");
    const option = agent.getByTestId("saved-reply-option-delivery");

    await draft.fill("안녕하세요.  감사합니다.");
    await draft.evaluate((field) => field.setSelectionRange("안녕하세요. ".length, "안녕하세요. ".length));
    await openPicker.click();
    const search = agent.getByRole("searchbox", { name: "저장 답변 검색" });
    await expect(search).toBeFocused();
    await search.fill("배송 조회");
    await expect(option).toBeVisible();
    await screenshot(agent, "saved-reply-picker", testInfo);
    await search.press("Enter");
    await expect(draft).toHaveValue(`안녕하세요. ${template} 감사합니다.`);
    await expect(draft).toBeFocused();
    await expect(widget.locator('[data-sender-type="agent"]')).toHaveCount(0);

    await draft.fill("https://example.test/support/delivery");
    await expect(results).toHaveCount(0);

    await draft.fill("한글  뒤에 이어집니다.");
    await draft.evaluate((field) => {
      field.setSelectionRange("한글 ".length, "한글 ".length);
      field.dispatchEvent(new CompositionEvent("compositionstart", { bubbles: true, data: "한" }));
    });
    await draft.pressSequentially("/de");
    await expect(results).toHaveCount(0);
    await draft.evaluate((field) => {
      field.dispatchEvent(new CompositionEvent("compositionend", { bubbles: true, data: "한글" }));
    });
    await expect(option).toBeVisible();
    await draft.press("Escape");
    await expect(results).toHaveCount(0);
    await draft.fill("문의하신 건은  도와드릴게요.");
    await draft.evaluate((field) => field.setSelectionRange("문의하신 건은 ".length, "문의하신 건은 ".length));
    await draft.pressSequentially("/delivery");
    await expect(option).toBeVisible();
    await draft.press("Enter");
    await expect(draft).toHaveValue(`문의하신 건은 ${template} 도와드릴게요.`);
    await expect(widget.locator('[data-sender-type="agent"]')).toHaveCount(0);

    await draft.fill("가".repeat(3_998));
    await openPicker.click();
    await expect(option).toBeVisible();
    await option.click();
    await expect(agent.getByTestId("reply-send")).toBeDisabled();
    await expect(agent.getByText("답변을 4,000자 이하로 줄여 주세요.")).toBeVisible();
    await expect(draft).toHaveValue("가".repeat(3_998) + template);

    const finalCopy = "고객님, 오늘 오후부터 배송을 조회하실 수 있어요.";
    await draft.fill(finalCopy);
    await record.getByRole("button", { name: "수정", exact: true }).click();
    await expect(owner.getByTestId("saved-reply-template")).toHaveValue(template);
    await owner.getByTestId("saved-reply-template").fill("새 안내입니다.");
    await owner.getByTestId("saved-reply-save").click();
    await expect(owner.getByText("저장 답변을 저장했습니다.", { exact: true })).toBeVisible();
    await expect(draft).toHaveValue(finalCopy);

    await record.getByRole("button", { name: "보관", exact: true }).click();
    await expect(record).toContainText("보관됨");
    await openPicker.click();
    await expect(results.getByText("일치하는 저장 답변이 없습니다.")).toBeVisible();
    await search.press("Escape");
    await expect(draft).toBeFocused();
    await expect(draft).toHaveValue(finalCopy);
    await agent.getByTestId("reply-send").click();
    await expect(widget.locator('[data-sender-type="agent"]').getByText(finalCopy)).toBeVisible();
    await screenshot(customer, "saved-reply-delivered-public", testInfo);

    await addSavedReply(owner, "처리 완료 안내", "done", "처리를 완료했습니다.");
    await agent.setViewportSize({ width: 390, height: 844 });
    await openPicker.click();
    const mobileOption = agent.getByTestId("saved-reply-option-done");
    await expect(mobileOption).toBeVisible();
    const viewport = await agent.evaluate(() => ({
      width: window.innerWidth, scrollWidth: document.documentElement.scrollWidth,
    }));
    expect(viewport.scrollWidth).toBeLessThanOrEqual(viewport.width);
    await mobileOption.click();
    await expect(draft).toHaveValue("처리를 완료했습니다.");
  } finally {
    await Promise.all([agentContext.close(), customerContext.close()]);
    support.close();
  }
});

test("a failed or delayed lookup preserves the draft and never crosses workspaces", async ({ page }) => {
  const state = fixture(true);
  await signIn(page, state.teammate_email, state.password, state.other_workspace_id);
  await page.getByTestId(`conversation-${state.other_conversation_id}`).click();
  const editor = page.getByTestId("reply-body");
  const failureRoute = /\/saved_replies\?/;
  const draft = "작성 중인 답변";
  const results = page.getByTestId("saved-reply-results");
  await editor.fill(draft);
  await page.route(failureRoute, async (route) => {
    await route.fulfill({ status: 503, json: { error: { code: "temporary", message: "Temporary error" } } });
  });
  await page.getByTestId("saved-reply-picker").click();
  await expect(results.getByRole("alert")).toContainText("저장 답변을 불러오지 못했습니다.");
  await expect(editor).toHaveValue(draft);
  await page.unroute(failureRoute);

  let startLookup;
  const lookupStarted = new Promise((resolve) => { startLookup = resolve; });
  let releaseLookup;
  const lookupReleased = new Promise((resolve) => { releaseLookup = resolve; });
  await page.route(failureRoute, async (route) => {
    startLookup();
    await lookupReleased;
    await route.fulfill({ json: { saved_replies: [
      { id: "old-result", name: "다른 워크스페이스 문구", shortcut: "outside", body: "이전 답변", version: 0, archived_at: null },
    ], next_cursor: null } }).catch(() => {});
  });
  try {
    await results.getByRole("button", { name: "다시 불러오기" }).click();
    await lookupStarted;
    await page.getByTestId("workspace-select").selectOption(state.workspace_id);
    await expect(page.getByTestId("workspace-select")).toHaveValue(state.workspace_id);
    await page.getByTestId(`conversation-${state.source_conversation_id}`).click();
    await editor.fill("새 워크스페이스의 초안");
    releaseLookup();
    await page.unrouteAll({ behavior: "wait" });
    await expect(results).toHaveCount(0);
    await expect(editor).toHaveValue("새 워크스페이스의 초안");
  } finally {
    releaseLookup();
    await page.unrouteAll({ behavior: "wait" });
  }
});
