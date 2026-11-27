import { ArrowLeft, Check, CornerUpLeft, LoaderCircle, MessageCircle, Send, UserRound } from "lucide-react";
import { type FormEvent, useCallback, useEffect, useRef, useState } from "react";
import { api, ApiError, collection, type Conversation, conversationPath, type Member, type Message, newMessageId } from "./api";
import { CustomerPanel } from "./customer-panel";
import { useConversationRead } from "./use-conversation-read";
import { useInboxResource } from "./use-inbox-resource";

const messageDate = new Intl.DateTimeFormat("ko-KR", { month: "long", day: "numeric", weekday: "long" });
const messageTime = new Intl.DateTimeFormat("ko-KR", { hour: "numeric", minute: "2-digit" });
const MAX_MESSAGE_LENGTH = 4000;

export function visitorLabel(id: string) {
  return `방문자 ${id.slice(0, 6).toUpperCase()}`;
}

export function ConversationDetail({
  conversation, token, workspaceId, members, revision, refresh, expire, back, openConversation, explicitlyOpened,
}: {
  conversation: Conversation;
  token: string;
  workspaceId: string;
  members?: Member[];
  revision: number;
  refresh: () => void;
  expire: () => void;
  back: () => void;
  openConversation: (id: string) => void;
  explicitlyOpened: boolean;
}) {
  const path = conversationPath(workspaceId, conversation.id);
  const name = conversation.customer_name || visitorLabel(conversation.id);
  const [draft, setDraft] = useState("");
  const [pending, setPending] = useState<"send" | "assign" | "status" | null>(null);
  const [error, setError] = useState("");
  const operation = useRef(false);
  const lastAttempt = useRef<{ body: string; id: string } | null>(null);
  const messageArea = useRef<HTMLDivElement>(null);
  const followLatest = useRef(true);
  const draftLength = Array.from(draft).length;
  const isResolved = conversation.status === "resolved";
  const load = useCallback((signal: AbortSignal) =>
    collection<"messages", Message>(path + "/messages", "messages", token, signal, { order: "position" }),
  [path, token]);
  const messages = useInboxResource(conversation.id, revision, load, expire);
  const lastMessageId = messages.value?.at(-1)?.id;

  useEffect(() => {
    if (followLatest.current && messageArea.current) {
      messageArea.current.scrollTop = messageArea.current.scrollHeight;
    }
  }, [lastMessageId]);

  useConversationRead({
    active: explicitlyOpened, area: messageArea, messages: messages.value,
    lastReadId: conversation.last_read_message_id, path, token, expire, onRead: refresh,
  });

  function monitorScroll() {
    const area = messageArea.current;
    if (area) followLatest.current = area.scrollHeight - area.scrollTop - area.clientHeight < 100;
  }

  async function mutate(kind: "send" | "assign" | "status", action: () => Promise<void>) {
    if (operation.current) return;
    operation.current = true;
    setPending(kind);
    setError("");
    try {
      await action();
      refresh();
    } catch (error) {
      if (error instanceof ApiError && error.status === 401) {
        expire();
      } else if (error instanceof ApiError && error.status === 409 && kind === "send") {
        lastAttempt.current = null;
        setError("중복 전송 요청이 충돌했습니다. 다시 보내 주세요.");
      } else {
        setError(kind === "send" ? "답변을 보내지 못했습니다. 다시 시도해 주세요." : "변경을 저장하지 못했습니다. 다시 시도해 주세요.");
      }
    } finally {
      operation.current = false;
      setPending(null);
    }
  }

  function send(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (isResolved || !draft.trim() || draftLength > MAX_MESSAGE_LENGTH) return;

    const body = draft;
    void mutate("send", async () => {
      const id = lastAttempt.current?.body === body ? lastAttempt.current.id : newMessageId();
      lastAttempt.current = { id, body };
      await api(path + "/messages", { token, method: "POST", body: { body, client_message_id: id } });
      lastAttempt.current = null;
      followLatest.current = true;
      setDraft("");
    });
  }

  return (
    <section className="conversation-detail" aria-label={name}>
      <header className="detail-header">
        <button type="button" className="icon-button detail-back" aria-label="상담 목록으로" onClick={back}>
          <ArrowLeft size={20} />
        </button>
        <span className="detail-avatar"><MessageCircle size={20} aria-hidden="true" /></span>
        <div className="detail-heading">
          <h2 id={`conversation-title-${conversation.id}`} tabIndex={-1}>{name}</h2>
          <span className={`conversation-status ${isResolved ? "resolved" : ""}`} data-testid="conversation-status">
            <i aria-hidden="true" />{isResolved ? "종료" : "진행 중"}
          </span>
        </div>
        <div className="detail-actions">
          <label className="assign-control" title="담당자 배정">
            <UserRound size={17} aria-hidden="true" />
            <span className="sr-only">담당자</span>
            <select value={conversation.assignee_id ?? ""} data-testid="assignee-select"
              disabled={pending !== null || !members}
              onChange={(event) => {
                const value = event.target.value || null;
                void mutate("assign", async () => {
                  await api(path, { token, method: "PATCH", body: { assignee_id: value } });
                });
              }}>
              <option value="">미배정</option>
              {members?.map((member) => <option key={member.id} value={member.id}>{member.email}</option>)}
            </select>
          </label>
          <button type="button" className="secondary-button" disabled={pending !== null}
            data-testid={isResolved ? "reopen-conversation" : "resolve-conversation"}
            onClick={() => void mutate("status", async () => {
              await api(path, { token, method: "PATCH", body: { status: isResolved ? "open" : "resolved" } });
            })}>
            {isResolved ? <CornerUpLeft size={16} aria-hidden="true" /> : <Check size={16} aria-hidden="true" />}
            {isResolved ? "다시 열기" : "상담 종료"}
          </button>
        </div>
      </header>

      <div className="messages" role="region" aria-label="메시지 기록" tabIndex={0} ref={messageArea} onScroll={monitorScroll}>
        {messages.loading && <p className="message-notice" role="status">메시지를 불러오는 중입니다.</p>}
        {messages.failed && <p className="message-notice" role="alert">메시지를 불러오지 못했습니다.</p>}
        {!messages.loading && !messages.failed && messages.value?.length === 0 && (
          <p className="message-notice">아직 메시지가 없습니다.</p>
        )}
        <ol className="message-list" data-testid="agent-message-list">
          {messages.value?.map((message, index, list) => {
            const date = new Date(message.created_at);
            const previous = list[index - 1];
            const startsDay = !previous || new Date(previous.created_at).toDateString() !== date.toDateString();
            const fromAgent = message.sender_type === "agent";
            return (
              <li key={message.id} className={fromAgent ? "from-agent" : "from-visitor"} data-testid="agent-message">
                {startsDay && <div className="message-date"><span>{messageDate.format(date)}</span></div>}
                <article>
                  <span className="message-author">{fromAgent ? "상담원" : "방문자"}</span>
                  <p className="message-bubble" data-read-candidate={fromAgent ? undefined : message.id}>{message.body}</p>
                  <time dateTime={message.created_at}>{messageTime.format(date)}</time>
                </article>
              </li>
            );
          })}
        </ol>
      </div>

      <div className="compose-area">
        {error && <p className="form-error" role="alert">{error}</p>}
        {isResolved ? (
          <p className="resolved-note">답변을 보내려면 대화를 다시 열어 주세요.</p>
        ) : (
          <form className="composer" onSubmit={send}>
            <label className="sr-only" htmlFor="reply-body">답변</label>
            <textarea id="reply-body" data-testid="reply-body" value={draft} rows={3}
              disabled={pending === "send"} placeholder="답변을 작성하세요"
              onChange={(event) => setDraft(event.target.value)}
              onKeyDown={(event) => {
                if (event.key === "Enter" && (event.metaKey || event.ctrlKey) && !event.nativeEvent.isComposing) {
                  event.preventDefault();
                  event.currentTarget.form?.requestSubmit();
                }
              }} />
            <div className="composer-footer">
              <span className={draftLength > MAX_MESSAGE_LENGTH ? "limit-exceeded" : ""}>
                {draftLength.toLocaleString("ko-KR")} / {MAX_MESSAGE_LENGTH.toLocaleString("ko-KR")}
              </span>
              <button className="primary-button" type="submit" data-testid="reply-send"
                disabled={pending !== null || !draft.trim() || draftLength > MAX_MESSAGE_LENGTH}>
                {pending === "send" ? <LoaderCircle size={15} className="spinner" /> : <Send size={15} />}
                답변 보내기
              </button>
            </div>
          </form>
        )}
      </div>
      <CustomerPanel conversationId={conversation.id} path={path} token={token} revision={revision}
        expire={expire} openConversation={openConversation} />
    </section>
  );
}
