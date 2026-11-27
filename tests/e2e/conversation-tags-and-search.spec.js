import { execFileSync } from "node:child_process";
import { readFile } from "node:fs/promises";
import { fileURLToPath } from "node:url";
import { expect, test } from "@playwright/test";

const repository = fileURLToPath(new URL("../../", import.meta.url));
const address = new URL(process.env.HELPDESK_E2E_URL ?? "http://127.0.0.1:3001");
const project = process.env.HELPDESK_E2E_PROJECT;

async function seedSearchWorkspace() {
  if (!["127.0.0.1", "localhost", "[::1]"].includes(address.hostname)) throw new Error("Use a disposable local installation.");
  const seed = await readFile(new URL("./seed.rb", import.meta.url), "utf8");
  const searchFixtures = `
    inbox = Inbox.find(data.fetch(:inbox_id))
    owner = User.find(data.fetch(:agent_id))
    visitor, = VisitorSession.issue!(inbox: inbox)
    match = CreateVisitorMessage.call(visitor_session: visitor, client_message_id: SecureRandom.uuid,
      body: "이전 결제 취소내역을 다시 확인하고 싶습니다.").message
    conversation = match.conversation
    conversation.contact.update!(name: "고객 김다솜")
    50.times do |index|
      PersistConversationMessage.call(conversation: conversation, agent: owner,
        client_message_id: SecureRandom.uuid, body: "추가 상담 기록 #{index + 1}")
    end
    next_visitor, = VisitorSession.issue!(inbox: inbox)
    untagged = CreateVisitorMessage.call(visitor_session: next_visitor, client_message_id: SecureRandom.uuid,
      body: "다른 상담의 배송 안내입니다.").message
    puts "HELPDESK_SEARCH_FIXTURES=#{data.merge(conversation: conversation.id, target: match.id, untagged: untagged.conversation_id).to_json}"
  `;
  const args = project ? ["-p", project] : [];
  const output = execFileSync("docker", ["compose", ...args, "exec", "-T", "backend", "bin/rails", "runner", "-"],
    { cwd: repository, input: seed + searchFixtures, encoding: "utf8" });
  const prefix = "HELPDESK_SEARCH_FIXTURES=";
  return JSON.parse(output.split("\n").find((line) => line.startsWith(prefix)).slice(prefix.length));
}

function responseFor(page, path, method) {
  return page.waitForResponse((event) => new URL(event.url()).pathname === path && event.request().method() === method);
}

async function signIn(page, email, password) {
  await page.goto(address.href);
  await page.getByTestId("agent-email").fill(email);
  await page.getByTestId("agent-password").fill(password);
  const login = responseFor(page, "/api/v1/agent/sessions", "POST");
  await page.getByTestId("agent-signin").click();
  const response = await login;
  expect(response.status()).toBe(201);
  await expect(page.getByTestId("agent-connection")).toHaveText("실시간 연결");
  return { Authorization: `Bearer ${(await response.json()).token}` };
}

async function createTag(page, tagsPath, name) {
  await page.getByTestId("tag-name").fill(name);
  const posted = responseFor(page, tagsPath, "POST");
  await page.getByTestId("tag-save").click();
  const response = await posted;
  expect(response.status()).toBe(201);
  return (await response.json()).tag.id;
}

async function search(page, path, text) {
  await page.getByTestId("conversation-search").fill(text);
  const result = page.waitForResponse((event) => new URL(event.url()).pathname === path && event.request().method() === "POST" &&
    event.request().postDataJSON()?.search_query === text.normalize("NFC"));
  await page.getByTestId("conversation-search-run").click();
  const response = await result;
  expect(response.status()).toBe(200);
  expect(new URL(response.url()).searchParams.has("search_query")).toBe(false);
  return (await response.json()).conversations;
}

test("staff tag and find past conversations across isolated browsers", async ({ browser, request }, testInfo) => {
  const fixture = await seedSearchWorkspace();
  const ownerContext = await browser.newContext({ viewport: { width: 1440, height: 900 } });
  const agentContext = await browser.newContext({ viewport: { width: 1440, height: 900 } });
  const outsideContext = await browser.newContext();
  const base = `/api/v1/workspaces/${fixture.workspace_id}`;
  const tagsPath = `${base}/tags`;
  const searchPath = `${base}/conversations/search`;
  const rowId = `conversation-${fixture.conversation}`;
  try {
    const owner = await ownerContext.newPage();
    const agent = await agentContext.newPage();
    const outside = await outsideContext.newPage();
    const [, agentAuth, outsideAuth] = await Promise.all([
      signIn(owner, fixture.email, fixture.password), signIn(agent, fixture.teammate_email, fixture.password),
      signIn(outside, fixture.other_email, fixture.password),
    ]);

    await owner.getByTestId("workspace-settings").click();
    const shipping = await createTag(owner, tagsPath, "배송");
    const refund = await createTag(owner, tagsPath, "환불");
    await owner.getByRole("button", { name: "상담함", exact: true }).click();
    await Promise.all([owner, agent].map((page) => page.getByTestId(rowId).click()));
    await Promise.all([owner, agent].map((page) => page.getByText("태그 붙이기", { exact: true }).click()));

    const shippingPath = `${base}/conversations/${fixture.conversation}/tags/${shipping}`;
    const shippingUrl = new URL(shippingPath, address).href;
    let pendingWrites = 0;
    let release;
    const bothDispatched = new Promise((resolve) => { release = resolve; });
    const hold = async (route) => {
      if (++pendingWrites === 2) release();
      await bothDispatched;
      await route.continue();
    };
    await Promise.all([owner, agent].map((page) => page.route(shippingUrl, hold)));
    const writes = [owner, agent].map((page) => responseFor(page, shippingPath, "PUT"));
    const [responses] = await Promise.all([
      Promise.all(writes), Promise.all([owner, agent].map((page) => page.getByTestId(`tag-add-${shipping}`).click())),
    ]);
    await Promise.all([owner, agent].map((page) => page.unroute(shippingUrl, hold)));
    for (const write of responses) expect((await write.json()).tags.map((tag) => tag.id)).toEqual([shipping]);
    for (const page of [owner, agent]) {
      await expect(page.getByTestId(`tag-remove-${shipping}`)).toHaveCount(1);
      await expect(page.getByTestId(rowId)).toContainText("배송");
    }

    await owner.getByTestId(`tag-add-${refund}`).click();
    await expect(agent.getByTestId(`tag-remove-${refund}`)).toBeVisible();
    await agent.getByTestId(`tag-remove-${shipping}`).click();
    await expect(owner.getByTestId(`tag-remove-${shipping}`)).toHaveCount(0);
    await owner.getByTestId(`tag-add-${shipping}`).click();
    await expect(agent.getByTestId(`tag-remove-${shipping}`)).toBeVisible();

    await owner.getByTestId("workspace-settings").click();
    await owner.getByTestId(`tag-edit-${shipping}`).click();
    await owner.getByTestId("tag-name").fill("배송 완료");
    await owner.getByTestId("tag-save").click();
    await expect(agent.getByTestId(rowId)).toContainText("배송 완료");
    await owner.getByTestId(`tag-archive-${shipping}`).click();
    await expect(owner.getByTestId(`catalog-tag-${shipping}`)).toContainText("보관됨");

    await agent.getByTestId(`conversation-${fixture.untagged}`).click();
    await agent.getByText("태그 붙이기", { exact: true }).click();
    await expect(agent.getByTestId(`tag-add-${refund}`)).toBeVisible();
    await expect(agent.getByTestId(`tag-add-${shipping}`)).toHaveCount(0);
    await agent.getByTestId(rowId).click();
    await agent.getByTestId("resolve-conversation").click();
    await expect(agent.getByTestId("conversation-status")).toHaveText("종료");
    await agent.getByTestId("inbox-status-filter").selectOption("resolved");
    await agent.locator("details").filter({ has: agent.getByLabel("검색할 태그 이름") }).locator("summary").click();
    await agent.getByTestId(`tag-filter-${shipping}`).check();
    await agent.getByTestId(`tag-filter-${refund}`).check();
    const normalized = await search(agent, searchPath, "취소내역".normalize("NFD"));
    expect(normalized.map((conversation) => conversation.id)).toEqual([fixture.conversation]);
    expect(normalized[0].search_match.message_id).toBe(fixture.target);
    await expect(agent.getByTestId(rowId)).toContainText("취소내역");

    const latest = await request.get(new URL(`${base}/conversations/${fixture.conversation}/timeline`, address).href, { headers: agentAuth });
    expect((await latest.json()).entries.some((entry) => entry.id === fixture.target)).toBe(false);
    await agent.getByTestId(rowId).click();
    const target = agent.getByTestId(`agent-public-message-${fixture.target}`);
    await expect(target).toBeFocused();
    await expect(target).toContainText("취소내역");
    const capture = testInfo.outputPath("helpdesk-conversation-tags-search.png");
    await agent.screenshot({ path: capture, animations: "disabled" });
    await testInfo.attach("tags and matching message", { path: capture, contentType: "image/png" });

    const nameOnly = await search(agent, searchPath, "김다솜");
    expect(nameOnly.map((conversation) => conversation.id)).toEqual([fixture.conversation]);
    expect(nameOnly[0].search_match).toBeUndefined();
    expect(await search(outside, `/api/v1/workspaces/${fixture.other_workspace_id}/conversations/search`, "취소내역")).toEqual([]);
    const crossWorkspace = await request.post(new URL(searchPath, address).href, {
      headers: outsideAuth, data: { search_query: "취소내역" },
    });
    expect(crossWorkspace.status()).toBe(404);
  } finally {
    await Promise.all([ownerContext.close(), agentContext.close(), outsideContext.close()]);
  }
});
