"use client";

import { ArrowUpRight, Mail, Send } from "lucide-react";
import { type FormEvent, useCallback, useEffect, useRef, useState } from "react";
import { api, ApiError, collection, type Message, newMessageId, type Session } from "./api";
import { AuthLayout } from "./auth-layout";
import { HelpdeskBrand } from "./brand";
import { useInboxResource } from "./use-inbox-resource";
import { AttachmentDraftFields, MessageAttachments, useAttachmentDraft } from "./message-attachments";

const base = "/customer_reply";
const referencePattern = /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}\.[A-Za-z0-9_-]{43}$/;
type ReplyLink = { reference: string; unsubscribe: boolean };
type Preview = { method: "member" | "anonymous"; support_url: string | null };
type ReplySession = Session & { conversation: { id: string; status: "open" | "resolved" } };

export function CustomerReplyReturn() {
  const [link, setLink] = useState<ReplyLink>();
  const [preview, setPreview] = useState<Preview>();
  const [unavailable, setUnavailable] = useState(false);
  const [ended, setEnded] = useState(false);
  const [pending, setPending] = useState(false);
  const [email, setEmail] = useState("");
  const [challenge, setChallenge] = useState(false);
  const [error, setError] = useState("");
  const [session, setSession] = useState<ReplySession>();

  useEffect(() => {
    const url = new URL(window.location.href);
    const fragment = new URLSearchParams(url.hash.slice(1));
    const reply = fragment.get("reply");
    const unsubscribe = fragment.get("unsubscribe");
    const reference = reply ?? unsubscribe;
    if (reference && referencePattern.test(reference) && !(reply && unsubscribe)) {
      setLink({ reference, unsubscribe: Boolean(unsubscribe) });
      url.hash = "";
      window.history.replaceState(window.history.state, "", url);
    } else {
      setUnavailable(true);
    }
  }, []);

  useEffect(() => {
    if (!link || link.unsubscribe) return;
    const controller = new AbortController();
    void api<Preview>(base + "/preview", { method: "POST", body: { reference: link.reference }, signal: controller.signal })
      .then(result => { if (!controller.signal.aborted) setPreview(result); })
      .catch(() => { if (!controller.signal.aborted) setUnavailable(true); });
    return () => controller.abort();
  }, [link]);

  const expire = useCallback(() => {
    setSession(undefined);
    setChallenge(false);
    setError("상담 인증이 만료되었어요. 이메일 코드를 다시 받아주세요.");
  }, []);

  async function act(event: FormEvent<HTMLFormElement>, stage: "challenge" | "session" | "unsubscribe") {
    event.preventDefault();
    if (!link || pending) return;
    const fields = new FormData(event.currentTarget);
    const address = stage === "challenge" ? String(fields.get("email") ?? "").trim() : email;
    const code = String(fields.get("code") ?? "").trim();
    const body = stage === "unsubscribe" ? { reference: link.reference } :
      { reference: link.reference, email: address, ...(stage === "session" ? { code } : {}) };
    setPending(true);
    setError("");
    try {
      const result = await api<ReplySession>(base + "/" + stage, { method: "POST", body });
      if (stage === "challenge") {
        setEmail(address);
        setChallenge(true);
      } else if (stage === "session") {
        setEmail("");
        setSession(result);
      } else {
        setEnded(true);
      }
    } catch (failure) {
      if (stage === "unsubscribe" && failure instanceof ApiError && failure.status === 404) {
        setUnavailable(true);
      } else {
        setError(stage === "session" ? "코드를 확인해주세요. 만료되었다면 새 코드를 받아주세요." :
          "요청을 처리하지 못했어요. 잠시 후 다시 시도해주세요.");
      }
    } finally {
      setPending(false);
    }
  }

  if (session) return <ReturnConversation session={session} expire={expire} />;

  const supportUrl = preview?.support_url;
  const title = link?.unsubscribe ? "상담 답변 알림 끄기" : "상담 답변 확인";
  return (
    <AuthLayout title={title}>
      {unavailable ? <p className="form-error" role="alert">이 링크를 사용할 수 없어요. 원래 문의한 사이트에서 상담을 확인해주세요.</p> :
        ended ? <p role="status">이 상담의 답변 이메일을 껐어요.</p> :
        link?.unsubscribe ? (
          <form onSubmit={event => void act(event, "unsubscribe")}>
            <p>이 상담의 새 답변 이메일을 중단할까요?</p>
            {error && <p className="form-error" role="alert">{error}</p>}
            <button type="submit" className="primary-button" disabled={pending}>알림 끄기</button>
          </form>
        ) : !preview ? <p role="status">상담 링크를 확인하고 있어요.</p> : (
          <>
            {supportUrl && (
              <a href={supportUrl} className={preview.method === "member" ? "primary-button reply-return-link" : "secondary-button reply-return-link"}
                rel="noreferrer" data-testid="reply-return-support">
                {preview.method === "member" ? "고객 사이트에서 로그인하고 확인" : "원래 브라우저에서 상담 열기"}
                <ArrowUpRight size={16} aria-hidden="true" />
              </a>
            )}
            {preview.method === "anonymous" && (!challenge ? (
              <form key="address" onSubmit={event => void act(event, "challenge")}>
                <label htmlFor="reply-return-email">알림을 받은 이메일 주소</label>
                <input id="reply-return-email" name="email" type="email" autoComplete="email" required
                  defaultValue={email} maxLength={254} disabled={pending} />
                {error && <p className="form-error" role="alert">{error}</p>}
                <button type="submit" className="primary-button" disabled={pending}><Mail size={16} aria-hidden="true" /> 인증 코드 받기</button>
              </form>
            ) : (
              <form key="code" onSubmit={event => void act(event, "session")}>
                <label htmlFor="reply-return-code">이메일 인증 코드</label>
                <p className="field-hint">받은 이메일에 있는 코드 6자리를 입력해주세요.</p>
                <input id="reply-return-code" name="code" inputMode="numeric" autoComplete="one-time-code"
                  required pattern="[0-9]{6}" disabled={pending} />
                {error && <p className="form-error" role="alert">{error}</p>}
                <button type="submit" className="primary-button" disabled={pending}>상담 확인</button>
                <button type="button" className="secondary-button" disabled={pending}
                  onClick={() => { setChallenge(false); setError(""); }}>이메일 수정 또는 코드 재발급</button>
              </form>
            ))}
            {preview.method === "member" && !supportUrl &&
              <p role="alert">원래 문의한 사이트에 로그인한 뒤 상담을 확인해주세요.</p>}
          </>
        )}
    </AuthLayout>
  );
}

function ReturnConversation({ session, expire }: { session: ReplySession; expire: () => void }) {
  const [revision, setRevision] = useState(0);
  const [draft, setDraft] = useState("");
  const [pending, setPending] = useState(false);
  const [error, setError] = useState("");
  const attempted = useRef<{ content: string; id: string } | null>(null);
  const area = useRef<HTMLOListElement>(null);
  const { token, conversation } = session;
  const files = useAttachmentDraft({ token, audience: "return", conversationId: conversation.id });
  const path = base + "/messages";
  const load = useCallback((signal: AbortSignal) => collection<"messages", Message>(path, "messages", token, signal), [path, token]);
  const messages = useInboxResource(token, revision, load, expire);
  const lastMessage = messages.value?.at(-1)?.id;

  useEffect(() => {
    const refresh = () => { if (document.visibilityState === "visible") setRevision(value => value + 1); };
    const timer = window.setInterval(refresh, 5500);
    const expiry = window.setTimeout(expire, Math.max(0, Date.parse(session.expires_at) - Date.now()));
    document.addEventListener("visibilitychange", refresh);
    return () => {
      clearTimeout(expiry);
      clearInterval(timer);
      document.removeEventListener("visibilitychange", refresh);
    };
  }, [expire, session.expires_at]);

  useEffect(() => {
    if (area.current) area.current.scrollTop = area.current.scrollHeight;
  }, [lastMessage]);

  const activity = useRef({ id: "", sequence: 0, active: false, lastRead: "" });
  const rememberVisible = useCallback((leave = false, heartbeat = false) => {
    const state = activity.current;
    const transcript = area.current;
    const active = !leave && Boolean(transcript) && document.visibilityState === "visible";
    if (!active && !state.active) return;

    let answer: string | undefined;
    if (active && transcript) {
      const bounds = transcript.getBoundingClientRect();
      const replies = Array.from(transcript.querySelectorAll<HTMLElement>("[data-reply-message]")).reverse();
      answer = replies.find(reply => {
        const rect = reply.getBoundingClientRect();
        return rect.bottom > Math.max(0, bounds.top) && rect.top < Math.min(window.innerHeight, bounds.bottom);
      })?.dataset.replyMessage;
    }
    if (active && state.active && !heartbeat && (!answer || answer === state.lastRead)) return;
    state.id ||= newMessageId();
    state.active = active;
    if (answer) state.lastRead = answer;
    void api(`/visitor/conversations/${conversation.id}/reply_presence`, {
      token, method: "PATCH",
      body: { tab_id: state.id, sequence: ++state.sequence, active, ...(answer ? { message_id: answer } : {}) },
      keepalive: !active,
    }).catch(() => { if (state.lastRead === answer) state.lastRead = ""; });
  }, [conversation.id, token]);

  useEffect(() => {
    function refresh() { rememberVisible(); }
    function leave() { rememberVisible(true); }
    document.addEventListener("visibilitychange", refresh);
    window.addEventListener("pagehide", leave);
    const heartbeat = window.setInterval(() => rememberVisible(false, true), 30000);
    refresh();
    return () => {
      clearInterval(heartbeat);
      document.removeEventListener("visibilitychange", refresh);
      window.removeEventListener("pagehide", leave);
      leave();
    };
  }, [rememberVisible]);

  useEffect(() => rememberVisible(), [lastMessage, rememberVisible]);

  async function send(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (files.blocked || (!draft.trim() && !files.ids.length) || pending) return;
    setPending(true);
    setError("");
    const attachment_ids = files.ids;
    const content = JSON.stringify([draft, attachment_ids]);
    const id = attempted.current?.content === content ? attempted.current.id : newMessageId();
    attempted.current = { content, id };
    try {
      await api(path, { token, method: "POST", body: { client_message_id: id, body: draft, attachment_ids } });
      attempted.current = null;
      setDraft("");
      files.clear();
      setRevision(value => value + 1);
    } catch (failure) {
      if (failure instanceof ApiError && failure.status === 401) expire();
      else {
        if (failure instanceof ApiError && failure.status === 409) attempted.current = null;
        setError("메시지를 보내지 못했어요. 다시 시도해주세요.");
      }
    } finally {
      setPending(false);
    }
  }

  return (
    <main className="reply-return-thread">
      <header><HelpdeskBrand /><h1>상담 답변</h1></header>
      <section className="reply-return-card" aria-label="상담 대화">
        {messages.loading && <p role="status">상담을 불러오는 중이에요.</p>}
        {messages.failed && <p className="form-error" role="alert">상담을 불러오지 못했어요.</p>}
        <ol className="reply-return-messages" data-testid="reply-return-messages" ref={area}
          tabIndex={0} aria-label="메시지 기록" onScroll={() => rememberVisible()}>
          {messages.value?.map(message => (
            <li key={message.id} data-sender={message.sender_type}>
              <strong>{message.sender_type === "agent" ? "상담원" : "나"}</strong>
              {message.body && <p data-reply-message={message.sender_type === "agent" ? message.id : undefined}>{message.body}</p>}
              {Boolean(message.attachments?.length) && (
                <div className="message-attachment-content" data-reply-message={message.sender_type === "agent" && !message.body ? message.id : undefined}>
                  <MessageAttachments files={message.attachments} token={token} />
                </div>
              )}
            </li>
          ))}
        </ol>
        <form onSubmit={event => void send(event)}>
          <label htmlFor="reply-return-message">추가 메시지</label>
          <textarea id="reply-return-message" maxLength={4000} rows={3} value={draft}
            onChange={event => setDraft(event.target.value)} disabled={pending} />
          <AttachmentDraftFields draft={files} disabled={pending} />
          {error && <p className="form-error" role="alert">{error}</p>}
          <button type="submit" className="primary-button" disabled={pending || files.blocked || (!draft.trim() && !files.ids.length)}>
            <Send size={16} aria-hidden="true" /> 보내기
          </button>
        </form>
      </section>
    </main>
  );
}
