import { subscribeToConversation } from "./cable.js";

const protocol = "opensaasfactory.helpdesk";
const options = new URLSearchParams(location.hash.slice(1));
const inbox = options.get("inbox");
const parentOrigin = options.get("parent");
const transcript = document.querySelector("[data-transcript]");
const intro = document.querySelector("[data-intro]");
const messages = document.querySelector("[data-messages]");
const composer = document.querySelector("[data-composer]");
const input = composer.elements.message;
const submit = composer.querySelector('button[type="submit"]');
const close = document.querySelector("[data-close]");
const notice = document.querySelector("[data-notice]");
const noticeText = document.querySelector("[data-notice-text]");
const retry = document.querySelector("[data-retry]");
const timeFormat = new Intl.DateTimeFormat("ko-KR", { hour: "numeric", minute: "2-digit" });

const messagePath = "/api/v1/visitor/conversation/messages";
const reconcileInterval = 30000;
const rendered = new Map();
let session;
let openingSession;
let disconnect;
let socketConnected = false;
let syncRequested = false;
let syncRunning = false;
let visible = false;
let initialized = false;
let sending = false;
let lastHistoryRead = 0;
let historyCursor;
let lastAttempt;

class RequestError extends Error {
  constructor(status, token) {
    super(`Helpdesk request failed with status ${status}`);
    this.status = status;
    this.token = token;
  }
}

function canEmbed() {
  if (window.parent === window || !/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(inbox ?? "")) return false;
  try {
    const url = new URL(parentOrigin);
    return ["http:", "https:"].includes(url.protocol) && url.origin === parentOrigin;
  } catch {
    return false;
  }
}

function postToParent(type, value = {}) {
  window.parent.postMessage({ protocol, type, ...value }, parentOrigin);
}

function updateNotice(text = "", canRetry = false) {
  notice.hidden = !text;
  noticeText.textContent = text;
  retry.hidden = !canRetry;
}

function updateComposer() {
  input.disabled = !session || sending;
  submit.disabled = input.disabled || !input.value.trim();
  submit.textContent = sending ? "전송 중" : "보내기";
}

function validSession(value) {
  return value && typeof value.token === "string" && typeof value.expires_at === "string"
    && /^[A-Za-z0-9_-]{43}$/.test(value.token) && Date.parse(value.expires_at) > Date.now();
}

async function request(path, { token, method = "GET", body } = {}) {
  const headers = { Accept: "application/json" };
  if (token) headers.Authorization = `Bearer ${token}`;
  if (body) headers["Content-Type"] = "application/json";
  const response = await fetch(path, {
    method,
    headers,
    body: body ? JSON.stringify(body) : undefined,
    credentials: "omit",
    cache: "no-store",
    signal: AbortSignal.timeout(12000),
  });
  if (!response.ok) throw new RequestError(response.status, token);
  return response.json();
}

function connectSocket() {
  if (!session || disconnect || document.visibilityState === "hidden") return;
  disconnect = subscribeToConversation(session.token, requestSync, connected => {
    socketConnected = connected;
  });
}

function handleVisibility(open) {
  visible = open;
  if (!open) return;
  connectSocket();
  requestSync();
}

function clearSession() {
  disconnect?.();
  disconnect = undefined;
  socketConnected = false;
  session = undefined;
  historyCursor = undefined;
  rendered.clear();
  messages.replaceChildren();
  intro.hidden = false;
  postToParent("session", { session: null });
  updateComposer();
}

async function openSession() {
  if (validSession(session)) return session;
  if (openingSession) return openingSession;
  if (session) clearSession();

  openingSession = (async () => {
    const value = await request(`/api/v1/inboxes/${inbox}/visitor_sessions`, { method: "POST" });
    if (!validSession(value)) throw new Error("Invalid visitor session");
    session = value;
    postToParent("session", { session });
    updateComposer();
    connectSocket();
    return session;
  })();
  try {
    return await openingSession;
  } finally {
    openingSession = undefined;
  }
}

function handleExpiredSession(error) {
  if (error.status !== 401 || session?.token !== error.token) return false;
  clearSession();
  requestSync();
  return true;
}

function renderMessage(message) {
  if (rendered.has(message.id)) return;
  const follow = transcript.scrollHeight - transcript.scrollTop - transcript.clientHeight < 64;
  const item = document.createElement("li");
  item.className = "message";
  item.dataset.messageId = message.id;
  item.dataset.senderType = message.sender_type;
  const meta = document.createElement("p");
  meta.className = "message-meta";
  const sender = document.createElement("span");
  sender.textContent = message.sender_type === "visitor" ? "나" : "상담원";
  meta.append(sender);
  const timestamp = new Date(message.created_at);
  if (!Number.isNaN(timestamp.getTime())) {
    const time = document.createElement("time");
    time.dateTime = message.created_at;
    time.textContent = timeFormat.format(timestamp);
    meta.append(time);
  }
  const content = document.createElement("p");
  content.className = "message-content";
  content.textContent = message.body;
  item.append(meta, content);

  const key = `${message.created_at}/${message.id}`;
  const last = messages.lastElementChild;
  if (!last || rendered.get(last.dataset.messageId).key <= key) {
    messages.append(item);
  } else {
    const next = Array.from(rendered.values()).filter(value => value.key > key)
      .reduce((first, value) => !first || value.key < first.key ? value : first, null);
    messages.insertBefore(item, next.item);
  }
  rendered.set(message.id, { key, item });
  intro.hidden = true;
  if (follow || message.sender_type === "visitor" && sending) transcript.scrollTop = transcript.scrollHeight;
}

function requestSync() {
  syncRequested = true;
  if (!syncRunning) void syncHistory();
}

async function syncHistory() {
  syncRunning = true;
  let resetCursor = false;
  try {
    while (syncRequested) {
      syncRequested = false;
      const { token } = await openSession();
      let after = historyCursor;
      do {
        const path = after ? `${messagePath}?after=${encodeURIComponent(after)}` : messagePath;
        let page;
        try {
          page = await request(path, { token });
        } catch (error) {
          if (after && error.status === 422 && !resetCursor) {
            resetCursor = true;
            historyCursor = undefined;
            syncRequested = true;
            break;
          }
          throw error;
        }
        if (session?.token !== token) break;
        for (const message of page.messages) renderMessage(message);
        if (page.messages.length) historyCursor = page.messages.at(-1).id;
        lastHistoryRead = Date.now();
        after = page.next_cursor;
      } while (after);
      if (!retry.hidden) updateNotice();
    }
  } catch (error) {
    if (!handleExpiredSession(error)) updateNotice("대화에 연결하지 못했어요.", true);
  } finally {
    syncRunning = false;
    if (syncRequested) requestSync();
  }
}

function messageId() {
  const bytes = crypto.getRandomValues(new Uint8Array(16));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  const hex = Array.from(bytes, byte => byte.toString(16).padStart(2, "0")).join("");
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
}

async function sendMessage(event) {
  event.preventDefault();
  const body = input.value;
  if (sending || !body.trim()) return;

  if (lastAttempt?.body !== body) lastAttempt = { body, client_message_id: messageId() };
  sending = true;
  updateNotice();
  updateComposer();

  try {
    const { token } = await openSession();
    const { message } = await request(messagePath, {
      token,
      method: "POST",
      body: lastAttempt,
    });
    input.value = "";
    lastAttempt = undefined;
    if (session?.token === token) renderMessage(message);
    requestSync();
  } catch (error) {
    const expired = handleExpiredSession(error);
    if (error.status === 409) lastAttempt = undefined;
    updateNotice(expired
      ? "상담 세션이 만료되었어요. 메시지를 다시 보내주세요."
      : "메시지를 보내지 못했어요. 다시 보내기를 눌러주세요.");
  } finally {
    sending = false;
    updateComposer();
    if (visible) input.focus({ preventScroll: true });
  }
}

if (canEmbed()) {
  window.addEventListener("message", event => {
    if (event.source !== window.parent || event.origin !== parentOrigin || event.data?.protocol !== protocol) return;
    const data = event.data;
    if (data.type === "init" && !initialized) {
      initialized = true;
      if (validSession(data.session)) session = data.session;
      updateComposer();
      handleVisibility(data.open === true);
    } else if (data.type === "visibility" && initialized) {
      handleVisibility(data.open === true);
    }
  });

  close.addEventListener("click", () => postToParent("close"));
  document.addEventListener("keydown", event => {
    if (event.key === "Escape") postToParent("close");
  });
  input.addEventListener("input", updateComposer);
  composer.addEventListener("submit", sendMessage);
  retry.addEventListener("click", requestSync);
  window.addEventListener("online", () => { if (visible) requestSync(); });
  document.addEventListener("visibilitychange", () => {
    if (!visible || document.visibilityState !== "visible") return;
    connectSocket();
    requestSync();
  });
  window.addEventListener("pagehide", () => {
    disconnect?.();
    disconnect = undefined;
    socketConnected = false;
  });
  window.addEventListener("pageshow", event => {
    if (!event.persisted || !visible) return;
    connectSocket();
    requestSync();
  });
  setInterval(() => {
    if (!initialized || !visible || document.visibilityState === "hidden") return;
    if (!socketConnected || Date.now() - lastHistoryRead >= reconcileInterval) requestSync();
  }, 6000);

  postToParent("ready");
} else {
  close.hidden = true;
  updateNotice("위젯 설치 코드로 고객 지원을 열어주세요.");
}
