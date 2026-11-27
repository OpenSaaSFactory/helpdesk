import { AtSign, LoaderCircle, LockKeyhole, X } from "lucide-react";
import { type FormEvent, type KeyboardEvent, useId, useLayoutEffect, useRef, useState } from "react";
import type { Member, NoteMention } from "./api";

export type NoteDraft = { body: string; mentions: NoteMention[] };
export const EMPTY_NOTE: NoteDraft = { body: "", mentions: [] };

type MentionQuery = { start: number; end: number; term: string };

function getQuery(draft: NoteDraft, field: HTMLTextAreaElement): MentionQuery | undefined {
  const caret = field.selectionEnd;
  if (field.selectionStart !== caret || draft.mentions.some((mention) => mention.start < caret && mention.end >= caret)) return;

  const match = /(?:^|\s)@([^\s]*)$/.exec(draft.body.slice(0, caret));
  if (!match) return;

  const tail = /^\S*/.exec(draft.body.slice(caret))?.[0] ?? "";
  return { start: caret - match[1].length - 1, end: caret + tail.length, term: match[1] };
}

function replaceRange(draft: NoteDraft, start: number, end: number, text: string): NoteDraft {
  const shift = text.length - (end - start);
  return {
    body: draft.body.slice(0, start) + text + draft.body.slice(end),
    mentions: draft.mentions.flatMap((mention) => {
      if (mention.end <= start) return [mention];
      if (mention.start < end) return [];
      return [{ ...mention, start: mention.start + shift, end: mention.end + shift }];
    }),
  };
}

function updateBody(draft: NoteDraft, body: string, caret: number): NoteDraft {
  const previous = draft.body;
  if (previous === body) return draft;
  if (!draft.mentions.length) return { body, mentions: [] };

  let start = 0;
  while (start < Math.min(previous.length, body.length, caret) && previous[start] === body[start]) start++;

  let oldEnd = previous.length;
  let newEnd = body.length;
  while (oldEnd > start && newEnd > Math.max(start, caret) && previous[oldEnd - 1] === body[newEnd - 1]) {
    oldEnd--;
    newEnd--;
  }
  return replaceRange(draft, start, oldEnd, body.slice(start, newEnd));
}

export function InternalNoteComposer({ draft, members, pending, busy, error, maxLength, onChange, onSubmit }: {
  draft: NoteDraft;
  members?: Member[];
  pending: boolean;
  busy: boolean;
  error: string;
  maxLength: number;
  onChange: (draft: NoteDraft) => void;
  onSubmit: (event: FormEvent<HTMLFormElement>) => void;
}) {
  const field = useRef<HTMLTextAreaElement>(null);
  const nextCaret = useRef<number | null>(null);
  const listId = useId();
  const [query, setQuery] = useState<MentionQuery>();
  const [activeIndex, setActiveIndex] = useState(0);
  const length = Array.from(draft.body).length;
  const candidates = query ? (members ?? []).filter((member) =>
    member.email.toLowerCase().includes(query.term.toLowerCase()),
  ) : [];
  const active = candidates.length ? activeIndex % candidates.length : 0;

  useLayoutEffect(() => {
    if (nextCaret.current === null || !field.current) return;

    field.current.focus();
    field.current.setSelectionRange(nextCaret.current, nextCaret.current);
    nextCaret.current = null;
  }, [draft.body]);

  useLayoutEffect(() => {
    if (query && candidates[active]) document.getElementById(`${listId}-${active}`)?.scrollIntoView({ block: "nearest" });
  }, [active, candidates.length, listId, query]);

  function updateQuery(next: NoteDraft, input: HTMLTextAreaElement) {
    const match = getQuery(next, input);
    setQuery((previous) => previous?.start === match?.start && previous?.end === match?.end && previous?.term === match?.term ? previous : match);
  }

  function beginMention() {
    const input = field.current;
    if (!input) return;

    const start = input.selectionStart;
    const characters = start === 0 || /\s/.test(draft.body[start - 1]) ? "@" : " @";
    nextCaret.current = start + characters.length;
    setActiveIndex(0);
    setQuery({ start: start + characters.length - 1, end: start + characters.length, term: "" });
    onChange(replaceRange(draft, start, input.selectionEnd, characters));
  }

  function choose(member: Member) {
    if (!query) return;

    const label = `@${member.email}`;
    const suffix = /\s/.test(draft.body[query.end] ?? "") ? "" : " ";
    const updated = replaceRange(draft, query.start, query.end, label + suffix);
    const end = query.start + label.length;
    updated.mentions.push({ user_id: member.id, start: query.start, end });
    updated.mentions.sort((left, right) => left.start - right.start);
    const caret = end + 1;
    setQuery(undefined);
    if (updated.body === draft.body) {
      field.current?.focus();
      field.current?.setSelectionRange(caret, caret);
    } else {
      nextCaret.current = caret;
    }
    onChange(updated);
  }

  function handleKeyboard(event: KeyboardEvent<HTMLTextAreaElement>) {
    if (event.nativeEvent.isComposing) return;

    if (event.key === "Enter" && (event.metaKey || event.ctrlKey)) {
      event.preventDefault();
      if (!busy) event.currentTarget.form?.requestSubmit();
    } else if (query && event.key === "Escape") {
      event.preventDefault();
      setQuery(undefined);
    } else if (query && candidates.length && event.key === "Enter") {
      event.preventDefault();
      choose(candidates[active]);
    } else if (query && candidates.length && (event.key === "ArrowDown" || event.key === "ArrowUp")) {
      event.preventDefault();
      const offset = event.key === "ArrowDown" ? 1 : -1;
      setActiveIndex((active + offset + candidates.length) % candidates.length);
    }
  }

  return (
    <form className="composer internal-note-composer" onSubmit={onSubmit}>
      <p className="internal-note-hint" id="internal-note-hint">워크스페이스 상담원에게만 표시됩니다.</p>
      {error && <p className="form-error" role="alert">{error}</p>}
      <label className="sr-only" htmlFor="internal-note-body">내부 메모 내용</label>
      <textarea id="internal-note-body" data-testid="internal-note-body" ref={field} value={draft.body} rows={3}
        aria-autocomplete="list" aria-controls={query ? listId : undefined}
        aria-activedescendant={query && candidates.length ? `${listId}-${active}` : undefined}
        aria-describedby="internal-note-hint" disabled={pending} placeholder="메모를 작성하거나 @로 동료를 멘션하세요"
        onChange={(event) => {
          const updated = updateBody(draft, event.currentTarget.value, event.currentTarget.selectionEnd);
          onChange(updated);
          setActiveIndex(0);
          updateQuery(updated, event.currentTarget);
        }} onSelect={(event) => {
          const input = event.currentTarget;
          if (draft.body === input.value) updateQuery(draft, input);
        }}
        onBlur={() => setQuery(undefined)} onKeyDown={handleKeyboard} />
      {query && (
        <div className="mention-picker">
          <ul id={listId} role="listbox" aria-label="멘션할 상담원" data-testid="internal-note-mentions">
            {candidates.map((candidate, index) => (
              <li key={candidate.id} id={`${listId}-${index}`} role="option" aria-selected={index === active}
                data-testid={`internal-note-mention-${candidate.id}`}
                onPointerMove={() => setActiveIndex(index)} onMouseDown={(event) => event.preventDefault()}
                onClick={() => choose(candidate)}>{candidate.email}</li>
            ))}
          </ul>
          <p className={candidates.length ? "sr-only" : ""} role="status">
            {candidates.length ? `멘션 후보 ${candidates.length}명` : members ? "일치하는 상담원이 없습니다." : "상담원을 불러오는 중입니다."}
          </p>
        </div>
      )}
      {draft.mentions.length > 0 && (
        <ul className="selected-mentions" aria-label="선택한 멘션">
          {draft.mentions.map((mention) => {
            const label = draft.body.slice(mention.start, mention.end);
            return (
              <li key={mention.start}>
                <span>{label}</span>
                <button type="button" aria-label={`${label} 멘션 제거`} disabled={pending}
                  onClick={() => onChange({ ...draft, mentions: draft.mentions.filter((item) => item !== mention) })}>
                  <X size={13} aria-hidden="true" />
                </button>
              </li>
            );
          })}
        </ul>
      )}
      <div className="composer-footer internal-note-footer">
        <button type="button" className="mention-button" onClick={beginMention} disabled={pending}
          aria-label="상담원 멘션" aria-expanded={Boolean(query)} title="상담원 멘션">
          <AtSign size={16} aria-hidden="true" />
        </button>
        <span className={length > maxLength ? "limit-exceeded" : ""}>
          {length.toLocaleString("ko-KR")} / {maxLength.toLocaleString("ko-KR")}
        </span>
        <button className="primary-button note-send" type="submit" data-testid="internal-note-send"
          disabled={busy || !draft.body.trim() || length > maxLength}>
          {pending ? <LoaderCircle size={15} className="spinner" aria-hidden="true" /> : <LockKeyhole size={15} aria-hidden="true" />}
          내부 메모 남기기
        </button>
      </div>
    </form>
  );
}
