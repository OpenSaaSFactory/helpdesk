import { ArrowLeft, Check, CornerUpLeft, LoaderCircle, LockKeyhole, MessageCircle, Send, UserRound } from "lucide-react";
import { type FormEvent, useRef, useState } from "react";
import { api, ApiError, type Conversation, conversationPath, type Member, newMessageId } from "./api";
import { ConversationTimeline, type TimelineLink } from "./conversation-timeline";
import { ConversationRoutingControls } from "./conversation-routing-controls";
import type { Team } from "./team-routing";
import { ConversationTagPicker } from "./conversation-tags";
import type { ConversationTag } from "./api";
import { CustomerPanel } from "./customer-panel";
import { EMPTY_NOTE, InternalNoteComposer } from "./internal-note-composer";
import { AttachmentDraftFields, useAttachmentDraft } from "./message-attachments";
import { useSavedReplyPicker } from "./saved-reply-picker";

const MAX_MESSAGE_LENGTH = 4000;
type Operation = "send" | "note" | "assign" | "status" | "routing";

export function visitorLabel(id: string) {
  return `방문자 ${id.slice(0, 6).toUpperCase()}`;
}

export function ConversationDetail({
  conversation, token, workspaceId, members, teams, revision, refresh, expire, back, openConversation, explicitlyOpened, timelineLink, tagCatalog,
}: {
  conversation: Conversation;
  token: string;
  workspaceId: string;
  members?: Member[];
  teams?: Team[];
  revision: number;
  refresh: () => void;
  expire: () => void;
  back: () => void;
  openConversation: (id: string) => void;
  explicitlyOpened: boolean;
  timelineLink?: TimelineLink;
  tagCatalog?: ConversationTag[];
}) {
  const path = conversationPath(workspaceId, conversation.id);
  const name = conversation.customer_name || visitorLabel(conversation.id);
  const [draft, setDraft] = useState("");
  const [noteDraft, setNoteDraft] = useState(EMPTY_NOTE);
  const [mode, setMode] = useState<"reply" | "note">("reply");
  const [pending, setPending] = useState<Operation | null>(null);
  const [error, setError] = useState("");
  const [noteError, setNoteError] = useState("");
  const [latestRequest, setLatestRequest] = useState(0);
  const [dismissedLink, setDismissedLink] = useState<TimelineLink>();
  const operation = useRef(false);
  const lastAttempt = useRef<{ content: string; id: string } | null>(null);
  const lastNoteAttempt = useRef<{ content: string; id: string } | null>(null);
  const draftLength = Array.from(draft).length;
  const files = useAttachmentDraft({ token, audience: "agent", workspaceId, conversationId: conversation.id });
  const isResolved = conversation.status === "resolved";
  const team = teams?.find((entry) => entry.id === conversation.team_id);
  const assignableMembers = conversation.team_id
    ? members?.filter((member) => team?.members.some((entry) => entry.user_id === member.id))
    : members;
  const savedReplies = useSavedReplyPicker({
    workspaceId, conversationId: conversation.id, token, draft, setDraft,
    disabled: isResolved || mode !== "reply" || pending !== null, expire,
  });

  function revealLatest() {
    setDismissedLink(timelineLink);
    setLatestRequest((value) => value + 1);
  }

  async function mutate(kind: Operation, action: () => Promise<void>) {
    if (operation.current) return false;
    operation.current = true;
    setPending(kind);
    if (kind === "note") setNoteError("");
    else setError("");
    try {
      await action();
      refresh();
      return true;
    } catch (error) {
      if (error instanceof ApiError && error.status === 401) {
        expire();
      } else if (error instanceof ApiError && error.status === 409 && kind === "send") {
        lastAttempt.current = null;
        setError("중복 전송 요청이 충돌했습니다. 다시 보내 주세요.");
      } else if (kind === "note") {
        if (error instanceof ApiError && error.status === 409) {
          lastNoteAttempt.current = null;
          setNoteError("중복 저장 요청이 충돌했습니다. 다시 저장해 주세요.");
        } else if (noteDraft.mentions.length > 0 && error instanceof ApiError && error.status === 422) {
          setNoteError("메모를 저장하지 못했습니다. 멘션할 수 있는 상담원을 다시 선택해 주세요.");
        } else {
          setNoteError("메모를 저장하지 못했습니다. 다시 시도해 주세요.");
        }
      } else {
        setError(kind === "send" ? "답변을 보내지 못했습니다. 다시 시도해 주세요." : "변경을 저장하지 못했습니다. 다시 시도해 주세요.");
      }
      return false;
    } finally {
      operation.current = false;
      setPending(null);
    }
  }

  function send(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (isResolved || files.blocked || (!draft.trim() && !files.ids.length) || draftLength > MAX_MESSAGE_LENGTH) return;

    const body = draft;
    const attachment_ids = files.ids;
    const content = JSON.stringify([body, attachment_ids]);
    void mutate("send", async () => {
      const id = lastAttempt.current?.content === content ? lastAttempt.current.id : newMessageId();
      lastAttempt.current = { id, content };
      await api(path + "/messages", { token, method: "POST", body: { body, client_message_id: id, attachment_ids } });
      lastAttempt.current = null;
      revealLatest();
      setDraft("");
      files.clear();
    });
  }

  function saveNote(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const { body, mentions } = noteDraft;
    if (!body.trim() || Array.from(body).length > MAX_MESSAGE_LENGTH) return;

    const content = JSON.stringify(noteDraft);
    void mutate("note", async () => {
      const id = lastNoteAttempt.current?.content === content ? lastNoteAttempt.current.id : newMessageId();
      lastNoteAttempt.current = { id, content };
      await api(path + "/notes", { token, method: "POST", body: { body, mentions, client_request_id: id } });
      lastNoteAttempt.current = null;
      setNoteDraft(EMPTY_NOTE);
      revealLatest();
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
            <i aria-hidden="true" />{isResolved ? "종료" : conversation.snoozed_until ? "보류" : "진행 중"}
          </span>
        </div>
        <div className="detail-actions">
          <label className="assign-control" title="담당자 배정">
            <UserRound size={17} aria-hidden="true" />
            <span className="sr-only">담당자</span>
            <select value={conversation.assignee_id ?? ""} data-testid="assignee-select"
              disabled={pending !== null || !assignableMembers || Boolean(conversation.team_id && !team)}
              onChange={(event) => {
                const value = event.target.value || null;
                void mutate("assign", async () => {
                  await api(path, { token, method: "PATCH", body: { assignee_id: value } });
                });
              }}>
              <option value="">미배정</option>
              {assignableMembers?.map((member) => <option key={member.id} value={member.id}>{member.email}</option>)}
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
        <ConversationRoutingControls conversation={conversation} teams={teams} busy={pending !== null}
          update={(fields) => mutate("routing", async () => {
            await api(path, { token, method: "PATCH", body: fields });
          })} />
      </header>

      <ConversationTimeline path={path} token={token} revision={revision} refresh={refresh} expire={expire}
        explicitlyOpened={explicitlyOpened} lastReadId={conversation.last_read_message_id}
        link={dismissedLink === timelineLink ? undefined : timelineLink} latestRequest={latestRequest} />

      <div className="compose-area">
        <div className="composer-modes" role="group" aria-label="작성 모드">
          <button type="button" aria-pressed={mode === "reply"} data-testid="public-reply-mode" onClick={() => setMode("reply")}>
            <MessageCircle size={15} aria-hidden="true" /> 고객 답변
          </button>
          <button type="button" className="private-mode" aria-pressed={mode === "note"}
            data-testid="internal-note-mode" onClick={() => setMode("note")}>
            <LockKeyhole size={15} aria-hidden="true" /> 내부 메모
          </button>
        </div>
        {error && <p className="form-error" role="alert">{error}</p>}
        {mode === "note" ? (
          <InternalNoteComposer draft={noteDraft} members={members} pending={pending === "note"} busy={pending !== null}
            error={noteError} maxLength={MAX_MESSAGE_LENGTH} onChange={setNoteDraft} onSubmit={saveNote} />
        ) : isResolved ? (
          <p className="resolved-note">답변을 보내려면 대화를 다시 열어 주세요.</p>
        ) : (
          <form className="composer" onSubmit={send}>
            <label className="sr-only" htmlFor="reply-body">답변</label>
            <textarea id="reply-body" data-testid="reply-body" value={draft} rows={3}
              disabled={pending === "send"} placeholder="답변을 작성하세요"
              {...savedReplies.editorProps}
              onKeyDown={(event) => {
                if (savedReplies.handleKeys(event)) return;
                if (event.key === "Enter" && (event.metaKey || event.ctrlKey) && !event.nativeEvent.isComposing) {
                  event.preventDefault();
                  event.currentTarget.form?.requestSubmit();
                }
              }} />
            {savedReplies.menu}
            <AttachmentDraftFields draft={files} disabled={pending === "send"} />
            {draftLength > MAX_MESSAGE_LENGTH &&
              <p className="form-error" role="status">답변을 4,000자 이하로 줄여 주세요.</p>}
            <div className={`composer-footer ${savedReplies.footerClassName}`}>
              {savedReplies.button}
              <span className={draftLength > MAX_MESSAGE_LENGTH ? "limit-exceeded" : ""}>
                {draftLength.toLocaleString("ko-KR")} / {MAX_MESSAGE_LENGTH.toLocaleString("ko-KR")}
              </span>
              <button className="primary-button" type="submit" data-testid="reply-send"
                disabled={pending !== null || files.blocked || (!draft.trim() && !files.ids.length) || draftLength > MAX_MESSAGE_LENGTH}>
                {pending === "send" ? <LoaderCircle size={15} className="spinner" /> : <Send size={15} />}
                답변 보내기
              </button>
            </div>
          </form>
        )}
      </div>
      <CustomerPanel conversationId={conversation.id} path={path} token={token} revision={revision}
        expire={expire} openConversation={openConversation}
        tagEditor={<ConversationTagPicker path={path} token={token} catalog={tagCatalog} tags={conversation.tags}
          refresh={refresh} expire={expire} />} />
    </section>
  );
}
