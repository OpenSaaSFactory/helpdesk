import { ArrowDown, ArrowRight, ArrowUp, LockKeyhole, UserRound } from "lucide-react";
import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import { api, type TimelineEntry, type TimelinePage } from "./api";
import { useConversationRead } from "./use-conversation-read";
import { useInboxResource } from "./use-inbox-resource";
import { MessageAttachments } from "./message-attachments";

const messageDate = new Intl.DateTimeFormat("ko-KR", { month: "long", day: "numeric", weekday: "long" });
const messageTime = new Intl.DateTimeFormat("ko-KR", { hour: "numeric", minute: "2-digit" });

type Destination = { mode: "latest" } | { mode: "older" | "newer"; cursor: string };
export type TimelineLink = { id: string; kind: "internal_note" | "message" };

function NoteBody({ entry }: { entry: Extract<TimelineEntry, { kind: "internal_note" }> }) {
  let offset = 0;
  return (
    <p className="internal-note-body">
      {entry.mentions.map((mention) => {
        const preceding = entry.body.slice(offset, mention.start);
        offset = mention.end;
        return <span key={mention.start}>{preceding}<strong>@{mention.name}</strong></span>;
      })}
      {entry.body.slice(offset)}
    </p>
  );
}

function TimelineItem({ entry, startsDay, highlighted, token }: {
  entry: TimelineEntry;
  startsDay: boolean;
  highlighted: boolean;
  token: string;
}) {
  const date = new Date(entry.created_at);
  const dateLabel = startsDay && <div className="message-date"><span>{messageDate.format(date)}</span></div>;
  const time = <time dateTime={entry.created_at}>{messageTime.format(date)}</time>;

  if (entry.kind === "message") {
    const fromAgent = entry.message.sender_type === "agent";
    return (
      <li className={fromAgent ? "from-agent" : "from-visitor"} data-testid="agent-message" data-timeline-entry={entry.id}>
        {dateLabel}
        <article tabIndex={-1} data-timeline-target={entry.id} data-testid={`agent-public-message-${entry.id}`}
          className={highlighted ? "targeted-search-message" : undefined}>
          <span className="message-author">{fromAgent ? entry.author?.name ?? "상담원" : "방문자"}</span>
          {entry.message.body && <p className="message-bubble" data-read-candidate={fromAgent ? undefined : entry.message.id}>
            {entry.message.body}
          </p>}
          {Boolean(entry.message.attachments?.length) && (
            <div className="message-attachment-content" data-read-candidate={!fromAgent && !entry.message.body ? entry.message.id : undefined}>
              <MessageAttachments files={entry.message.attachments} token={token} />
            </div>
          )}
          {time}
        </article>
      </li>
    );
  }

  if (entry.kind === "internal_note") {
    return (
      <li data-timeline-entry={entry.id}>
        {dateLabel}
        <article className={`internal-note-entry${highlighted ? " targeted" : ""}`} tabIndex={-1}
          aria-labelledby={`note-title-${entry.id}`} data-timeline-target={entry.id} data-testid={`agent-internal-note-${entry.id}`}
          data-highlighted={highlighted || undefined}>
          <span className="internal-note-heading" id={`note-title-${entry.id}`}>
            <LockKeyhole size={14} aria-hidden="true" /> 내부 메모
          </span>
          <span className="message-author">{entry.author.name}</span>
          <NoteBody entry={entry} />
          {time}
        </article>
      </li>
    );
  }

  return (
    <li data-timeline-entry={entry.id} data-testid={`agent-assignment-event-${entry.id}`}>
      {dateLabel}
      <div className="assignment-entry">
        <UserRound size={14} aria-hidden="true" />
        <span><strong>{entry.actor.name}</strong> 님이 담당자를 변경했습니다.</span>
        <span className="assignment-participants">
          {entry.previous_assignee?.name ?? "미배정"}<ArrowRight size={12} aria-hidden="true" />
          <span className="sr-only">에서</span>{entry.assignee?.name ?? "미배정"}
        </span>
        {time}
      </div>
    </li>
  );
}

export function ConversationTimeline({ path, token, revision, expire, refresh, explicitlyOpened, lastReadId, link, latestRequest }: {
  path: string;
  token: string;
  revision: number;
  expire: () => void;
  refresh: () => void;
  explicitlyOpened: boolean;
  lastReadId?: string | null;
  link?: TimelineLink;
  latestRequest: number;
}) {
  const area = useRef<HTMLDivElement>(null);
  const followLatest = useRef(true);
  const positioned = useRef<{ scope: string; target?: TimelineLink }>(null);
  const [pageSelection, setPageSelection] = useState<{ link?: TimelineLink; latestRequest: number; page: Destination }>();
  const page = pageSelection?.latestRequest === latestRequest && pageSelection.link === link ? pageSelection.page : undefined;
  const cursor = page && page.mode !== "latest" ? page.cursor : undefined;
  const target = !page ? link : undefined;
  const latest = !cursor && !target;
  const scope = cursor ?? (target ? `${target.kind}/${target.id}` : "latest");
  const load = useCallback((signal: AbortSignal) => {
    const params = new URLSearchParams();
    if (cursor) params.set("cursor", cursor);
    if (target) params.set(target.kind === "message" ? "around_message" : "around", target.id);
    return api<TimelinePage>(`${path}/timeline${params.size ? `?${params}` : ""}`, { token, signal });
  }, [target, cursor, path, token]);
  const timeline = useInboxResource(scope, revision, load, expire);
  const entries = timeline.value?.entries;
  const publicMessages = useMemo(() => entries?.flatMap((entry) => entry.kind === "message" ? [entry.message] : []), [entries]);

  useLayoutEffect(() => {
    const box = area.current;
    if (!box || !entries) return;

    if (positioned.current?.scope !== scope || positioned.current?.target !== target) {
      positioned.current = { scope, target };
      followLatest.current = latest;
      if (target) {
        const entry = box.querySelector<HTMLElement>(`[data-timeline-target="${CSS.escape(target.id)}"]`);
        if (entry) {
          entry.focus({ preventScroll: true });
          const bounds = box.getBoundingClientRect();
          const position = entry.getBoundingClientRect();
          box.scrollTop += position.top - bounds.top - Math.max(0, (bounds.height - position.height) / 2);
        }
      } else if (page?.mode === "older") {
        box.scrollTop = box.scrollHeight;
        box.focus({ preventScroll: true });
      } else if (page?.mode === "newer") {
        box.scrollTop = 0;
        box.focus({ preventScroll: true });
      }
    }
    if (latest && followLatest.current) box.scrollTop = box.scrollHeight;
  }, [target, entries, latest, page, scope]);

  useEffect(() => {
    if (!latestRequest || !latest || !area.current) return;
    followLatest.current = true;
    area.current.scrollTop = area.current.scrollHeight;
  }, [latestRequest, latest]);

  useConversationRead({
    active: explicitlyOpened, area, messages: publicMessages, lastReadId, path, token, expire, onRead: refresh,
  });

  function selectPage(page: Destination) {
    setPageSelection({ link, latestRequest, page });
  }

  return (
    <div className="messages" role="region" aria-label="상담 타임라인" tabIndex={0} ref={area} onScroll={() => {
      const box = area.current;
      if (box) followLatest.current = box.scrollHeight - box.scrollTop - box.clientHeight < 100;
    }}>
      {timeline.loading && <p className="message-notice" role="status">상담 기록을 불러오는 중입니다.</p>}
      {timeline.failed && (
        <div className="timeline-controls">
          <p className="message-notice" role="alert">{target ? "이 기록을 열 수 없습니다." : "상담 기록을 불러오지 못했습니다."}</p>
          <button className="secondary-button" type="button" onClick={refresh}>다시 불러오기</button>
        </div>
      )}
      {entries?.length === 0 && <p className="message-notice">아직 메시지가 없습니다.</p>}
      {timeline.value?.previous_cursor && (
        <div className="timeline-controls">
          <button type="button" className="secondary-button" data-testid="timeline-load-older" onClick={() => {
            const cursor = timeline.value?.previous_cursor;
            if (cursor) selectPage({ mode: "older", cursor });
          }}><ArrowUp size={14} aria-hidden="true" />이전 기록 보기</button>
        </div>
      )}
      <ol className="message-list" data-testid="agent-message-list">
        {entries?.map((entry, index) => {
          const previous = entries[index - 1];
          const startsDay = !previous || new Date(previous.created_at).toDateString() !== new Date(entry.created_at).toDateString();
          return <TimelineItem key={`${entry.kind}/${entry.id}`} entry={entry} startsDay={startsDay} token={token}
            highlighted={target?.id === entry.id && target.kind === entry.kind} />;
        })}
      </ol>
      {!latest && (
        <div className="timeline-controls">
          {timeline.value?.next_cursor && (
            <button type="button" className="secondary-button" data-testid="timeline-load-newer" onClick={() => {
              const cursor = timeline.value?.next_cursor;
              if (cursor) selectPage({ mode: "newer", cursor });
            }}><ArrowDown size={14} aria-hidden="true" />다음 기록 보기</button>
          )}
          <button type="button" className="secondary-button" data-testid="timeline-latest" onClick={() => selectPage({ mode: "latest" })}>
            최신 기록으로
          </button>
        </div>
      )}
    </div>
  );
}
