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
const memberBadge = document.querySelector("[data-member-badge]");
const newConversation = document.querySelector("[data-new-conversation]");
const notice = document.querySelector("[data-notice]");
const noticeText = document.querySelector("[data-notice-text]");
const retry = document.querySelector("[data-retry]");
const timeFormat = new Intl.DateTimeFormat("ko-KR", { hour: "numeric", minute: "2-digit" });

const messagePath = "/api/v1/visitor/conversation/messages";
const reconcileInterval = 30000;
const rendered = new Map();
const pendingRevocations = new Map();
let view;
let visible = false;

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
  input.disabled = !validSession(view?.session) || view.sending || view.starting;
  submit.disabled = input.disabled || !input.value.trim();
  submit.textContent = view?.sending ? "전송 중" : "보내기";
  memberBadge.hidden = !view?.member || !validSession(view.session);
  newConversation.hidden = memberBadge.hidden || view?.conversation?.status !== "resolved";
  newConversation.disabled = input.disabled;
}

function validSession(value) {
  return value && typeof value.token === "string" && typeof value.expires_at === "string"
    && /^[A-Za-z0-9_-]{43}$/.test(value.token) && Date.parse(value.expires_at) > Date.now();
}

function validConversation(value) {
  return Boolean(value && typeof value.id === "string" && ["open", "resolved"].includes(value.status));
}

async function request(path, { token, method = "GET", body, signal, keepalive } = {}) {
  const headers = { Accept: "application/json" };
  if (token) headers.Authorization = `Bearer ${token}`;
  if (body) headers["Content-Type"] = "application/json";
  const response = await fetch(path, {
    method,
    headers,
    body: body ? JSON.stringify(body) : undefined,
    credentials: "omit",
    cache: "no-store",
    keepalive,
    signal: signal ? AbortSignal.any([signal, AbortSignal.timeout(12000)]) : AbortSignal.timeout(12000),
  });
  if (!response.ok) throw new RequestError(response.status, token);
  return response.status === 204 ? undefined : response.json();
}

function connectSocket(context) {
  if (context !== view || !validSession(context.session) || context.disconnect ||
      !visible || document.visibilityState === "hidden") return;
  context.disconnect = subscribeToConversation(context.session.token, () => requestSync(context), connected => {
    context.socketConnected = connected;
  });
}

function disconnectSocket(context) {
  context.disconnect?.();
  context.disconnect = undefined;
  context.socketConnected = false;
}

function clearHistory(context) {
  context.historyCursor = undefined;
  context.lastHistoryRead = 0;
  rendered.clear();
  messages.replaceChildren();
  intro.hidden = false;
}

function revokeMemberSession(session) {
  if (!validSession(session) || pendingRevocations.has(session.token)) return;
  pendingRevocations.set(session.token, { expiresAt: Date.parse(session.expires_at), inFlight: false });
  flushRevocations();
}

function flushRevocations() {
  for (const [token, pending] of pendingRevocations) {
    if (pending.expiresAt <= Date.now()) {
      pendingRevocations.delete(token);
      continue;
    }
    if (pending.inFlight) continue;

    pending.inFlight = true;
    void request("/api/v1/visitor/session", { token, method: "DELETE", keepalive: true }).then(() => {
      pendingRevocations.delete(token);
    }).catch(error => {
      if (error.status === 401) pendingRevocations.delete(token);
      else pending.inFlight = false;
    });
  }
}

function replaceView({ member, generation, session }) {
  if (view) {
    disconnectSocket(view);
    clearTimeout(view.expiryTimer);
    view.controller.abort();
    if (view.member && view.session) revokeMemberSession(view.session);
  }
  view = {
    member,
    generation: generation ?? 0,
    session: !member && validSession(session) ? session : undefined,
    controller: new AbortController(),
    socketConnected: false,
    syncRunning: false,
    syncRequested: false,
    conversationRevision: 0,
    lastHistoryRead: 0,
  };
  input.value = "";
  updateNotice();
  clearHistory(view);
  updateComposer();
}

function handleVisibility(open) {
  visible = open;
  if (!open) {
    if (view.member) replaceView({ member: true, generation: view.generation });
    else disconnectSocket(view);
    return;
  }
  connectSocket(view);
  requestSync(view);
}

function clearExpiredSession(context) {
  disconnectSocket(context);
  clearTimeout(context.expiryTimer);
  context.session = undefined;
  clearHistory(context);
  if (!context.member) postToParent("session", { generation: context.generation, session: null });
  updateComposer();
}

function requestProof(context) {
  const signal = context.controller.signal;
  return new Promise((resolve, reject) => {
    const id = messageId();
    function settle(proof, error) {
      clearTimeout(timer);
      signal.removeEventListener("abort", cancel);
      context.proofReply = undefined;
      if (proof) resolve(proof);
      else reject(error ?? new Error("Unable to verify member identity"));
    }
    function cancel() {
      settle(undefined, signal.reason);
    }
    const timer = setTimeout(() => settle(), 12000);
    context.proofReply = { id, settle };
    if (signal.aborted) cancel();
    else {
      signal.addEventListener("abort", cancel, { once: true });
      postToParent("proof-request", { id, generation: context.generation });
    }
  });
}

function attachMemberSession(context, session) {
  context.session = session;
  context.contactId = session.contact_id;
  if (!context.conversation && validConversation(session.conversation)) context.conversation = session.conversation;
  context.expiryTimer = setTimeout(() => requestSync(context), Math.max(0, Date.parse(session.expires_at) - Date.now()));
}

async function openSession(context) {
  context.controller.signal.throwIfAborted();
  if (validSession(context.session)) return context.session;
  if (context.openingSession) return context.openingSession;
  if (context.session) clearExpiredSession(context);

  context.openingSession = (async () => {
    let value;
    if (context.member) {
      const proof = await requestProof(context);
      context.controller.signal.throwIfAborted();
      // Allow an in-flight exchange to finish so a token issued during an identity
      // change can still be revoked.
      value = await request(`/api/v1/inboxes/${inbox}/member_sessions`, {
        method: "POST", body: { identity_token: proof },
      });
      if (!validSession(value)) throw new Error("Invalid member session");
      if (context !== view || typeof value.contact_id !== "string") {
        revokeMemberSession(value);
        context.controller.signal.throwIfAborted();
        throw new Error("Invalid member contact");
      }
      if (context.contactId && context.contactId !== value.contact_id) {
        replaceView({ member: true, generation: context.generation });
        attachMemberSession(view, value);
        connectSocket(view);
        requestSync(view);
        context.controller.signal.throwIfAborted();
      }
      attachMemberSession(context, value);
    } else {
      value = await request(`/api/v1/inboxes/${inbox}/visitor_sessions`, {
        method: "POST", signal: context.controller.signal,
      });
      context.controller.signal.throwIfAborted();
      if (!validSession(value)) throw new Error("Invalid visitor session");
      context.session = value;
      postToParent("session", { generation: context.generation, session: value });
    }
    updateComposer();
    connectSocket(context);
    return context.session;
  })();
  try {
    return await context.openingSession;
  } finally {
    context.openingSession = undefined;
  }
}

function handleExpiredSession(context, error) {
  if (error.status !== 401 || !context.session || context.session.token !== error.token) return false;
  clearExpiredSession(context);
  requestSync(context);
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
  if (follow || message.sender_type === "visitor" && view.sending) transcript.scrollTop = transcript.scrollHeight;
}

function requestSync(context = view) {
  if (!visible || !context || context !== view) return;
  context.syncRequested = true;
  if (!context.syncRunning) void syncHistory(context);
}

async function syncHistory(context) {
  context.syncRunning = true;
  let resetCursor = false;
  try {
    while (context.syncRequested && context === view && visible) {
      context.syncRequested = false;
      const { token } = await openSession(context);
      const revision = context.conversationRevision;
      let after = context.historyCursor;
      do {
        const params = new URLSearchParams();
        if (after) params.set("after", after);
        if (context.member && context.conversation) params.set("conversation_id", context.conversation.id);
        const path = params.size ? `${messagePath}?${params}` : messagePath;
        let page;
        try {
          page = await request(path, { token, signal: context.controller.signal });
        } catch (error) {
          if (revision !== context.conversationRevision) break;
          if (after && error.status === 422 && !resetCursor) {
            resetCursor = true;
            context.historyCursor = undefined;
            context.syncRequested = true;
            break;
          }
          throw error;
        }
        if (context !== view || context.session?.token !== token) return;
        if (revision !== context.conversationRevision) break;
        if (context.member && validConversation(page.conversation)) {
          if (context.conversation && context.conversation.id !== page.conversation.id) break;
          context.conversation = page.conversation;
        }
        for (const message of page.messages) renderMessage(message);
        if (page.messages.length) context.historyCursor = page.messages.at(-1).id;
        context.lastHistoryRead = Date.now();
        after = page.next_cursor;
      } while (after);
      if (context === view) {
        if (!retry.hidden) updateNotice();
        updateComposer();
      }
    }
  } catch (error) {
    if (context === view && !handleExpiredSession(context, error)) {
      updateNotice(context.member ? "회원 상담에 연결하지 못했어요." : "대화에 연결하지 못했어요.", true);
    }
  } finally {
    context.syncRunning = false;
    if (context.syncRequested) requestSync(context);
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
  const context = view;
  const body = input.value;
  if (!context || context.sending || context.starting || !body.trim()) return;

  if (context.lastAttempt?.body !== body) {
    context.lastAttempt = { body, client_message_id: messageId() };
    if (context.member && context.conversation) context.lastAttempt.conversation_id = context.conversation.id;
  }
  context.sending = true;
  updateNotice();
  updateComposer();

  try {
    const { token } = await openSession(context);
    const { message } = await request(messagePath, {
      token,
      method: "POST",
      body: context.lastAttempt,
      signal: context.controller.signal,
    });
    if (context !== view || context.session?.token !== token) return;
    input.value = "";
    context.lastAttempt = undefined;
    if (context.member) {
      context.conversation = { id: message.conversation_id, status: "open" };
    }
    renderMessage(message);
    requestSync(context);
  } catch (error) {
    if (context !== view) return;
    const expired = handleExpiredSession(context, error);
    if (error.status === 409) context.lastAttempt = undefined;
    updateNotice(expired
      ? "상담 세션이 만료되었어요. 메시지를 다시 보내주세요."
      : "메시지를 보내지 못했어요. 다시 보내기를 눌러주세요.");
  } finally {
    context.sending = false;
    if (context === view) {
      updateComposer();
      if (visible) input.focus({ preventScroll: true });
    }
  }
}

async function startConversation() {
  const context = view;
  if (!context?.member || context.conversation?.status !== "resolved" ||
      context.sending || context.starting) return;

  const previousId = context.conversation.id;
  context.starting = true;
  updateNotice();
  updateComposer();

  try {
    const { token } = await openSession(context);
    const { conversation } = await request("/api/v1/visitor/conversations", {
      token,
      method: "POST",
      body: { previous_conversation_id: previousId },
      signal: context.controller.signal,
    });
    if (context !== view || context.session?.token !== token) return;
    if (!validConversation(conversation)) throw new Error("Invalid new conversation");
    context.conversationRevision += 1;
    context.conversation = conversation;
    context.lastAttempt = undefined;
    input.value = "";
    clearHistory(context);
    requestSync(context);
  } catch (error) {
    if (context === view && !handleExpiredSession(context, error)) {
      updateNotice("새 문의를 시작하지 못했어요. 현재 상담 상태를 확인해 주세요.", true);
      if (error.status === 409) requestSync(context);
    }
  } finally {
    context.starting = false;
    if (context === view) updateComposer();
  }
}

if (canEmbed()) {
  window.addEventListener("message", event => {
    if (event.source !== window.parent || event.origin !== parentOrigin || event.data?.protocol !== protocol) return;
    const data = event.data;
    if (data.type === "init" && !view) {
      replaceView({ member: data.member === true, generation: data.generation, session: data.session });
      handleVisibility(data.open === true);
    } else if (data.type === "identity" && view && data.generation > view.generation) {
      replaceView({ member: data.member === true, generation: data.generation, session: data.session });
      connectSocket(view);
      requestSync(view);
    } else if (data.type === "proof-result" && view?.member && data.generation === view.generation &&
               view.proofReply?.id === data.id) {
      view.proofReply.settle(data.proof);
    } else if (data.type === "visibility" && view) {
      handleVisibility(data.open === true);
    }
  });

  close.addEventListener("click", () => postToParent("close"));
  document.addEventListener("keydown", event => {
    if (event.key === "Escape") postToParent("close");
  });
  input.addEventListener("input", updateComposer);
  composer.addEventListener("submit", sendMessage);
  retry.addEventListener("click", () => requestSync());
  newConversation.addEventListener("click", startConversation);
  window.addEventListener("online", () => {
    flushRevocations();
    if (visible) requestSync();
  });
  document.addEventListener("visibilitychange", () => {
    if (!visible || document.visibilityState !== "visible") return;
    connectSocket(view);
    requestSync();
  });
  window.addEventListener("pagehide", () => {
    if (!view) return;
    if (view.member) replaceView({ member: true, generation: view.generation });
    else disconnectSocket(view);
  });
  window.addEventListener("pageshow", event => {
    if (!event.persisted || !visible) return;
    connectSocket(view);
    requestSync();
  });
  setInterval(() => {
    flushRevocations();
    if (!view || !visible || document.visibilityState === "hidden") return;
    if (!validSession(view.session) || !view.socketConnected ||
        Date.now() - view.lastHistoryRead >= reconcileInterval) requestSync();
  }, 6000);

  postToParent("ready");
} else {
  close.hidden = true;
  updateNotice("위젯 설치 코드로 고객 지원을 열어주세요.");
}
