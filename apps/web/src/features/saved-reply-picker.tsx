import { Bookmark, X } from "lucide-react";
import { type ChangeEvent, type KeyboardEvent, type SyntheticEvent, useEffect, useId, useRef, useState } from "react";
import { api, ApiError } from "./api";
import styles from "./saved-reply.module.css";

export type SavedReply = {
  id: string;
  name: string;
  shortcut: string;
  body: string;
  archived_at: string | null;
  version: number;
};

export type SavedReplyPage = { saved_replies: SavedReply[]; next_cursor: string | null };

export function savedRepliesPath(workspaceId: string) {
  return `/workspaces/${encodeURIComponent(workspaceId)}/saved_replies`;
}

type Range = { start: number; end: number };
type Trigger = Range & { mode: "button" | "shortcut"; query: string; scope: string };
type Lookup = { trigger: Trigger; page?: SavedReplyPage; failed: boolean };

function slashTrigger(field: HTMLTextAreaElement): Omit<Trigger, "scope"> | undefined {
  const cursor = field.selectionEnd;
  if (field.selectionStart !== cursor) return;

  const match = /(?:^|\s)\/([a-z0-9_-]{0,64})$/i.exec(field.value.slice(0, cursor));
  if (!match) return;

  const query = match[1];
  const start = cursor - query.length - 1;
  const rest = /^[a-z0-9_-]*/i.exec(field.value.slice(cursor))?.[0].length ?? 0;
  if (query.length + rest > 64) return;

  return { mode: "shortcut", start, end: cursor + rest, query };
}

export function useSavedReplyPicker({ workspaceId, conversationId, token, draft, setDraft, disabled, expire }: {
  workspaceId: string;
  conversationId: string;
  token: string;
  draft: string;
  setDraft: (draft: string) => void;
  disabled: boolean;
  expire: () => void;
}) {
  const scope = `${workspaceId}/${conversationId}`;
  const editor = useRef<HTMLTextAreaElement>(null);
  const panel = useRef<HTMLDivElement>(null);
  const opener = useRef<HTMLButtonElement>(null);
  const search = useRef<HTMLInputElement>(null);
  const suppressed = useRef<Range | undefined>(undefined);
  const composing = useRef(false);
  const id = useId();
  const [requested, setRequested] = useState<Trigger>();
  const [lookup, setLookup] = useState<Lookup>();
  const [active, setActive] = useState(0);
  const trigger = requested?.scope === scope && !disabled ? requested : undefined;
  const current = lookup?.trigger === trigger ? lookup : undefined;
  const items = current?.page?.saved_replies ?? [];
  const highlighted = items[active] ? active : 0;
  const activeId = items[highlighted] ? `${id}-option-${items[highlighted].id}` : undefined;

  useEffect(() => {
    if (disabled) {
      suppressed.current = undefined;
      composing.current = false;
      setRequested(undefined);
    }
  }, [disabled]);

  useEffect(() => {
    if (!trigger) return;
    const controller = new AbortController();
    const timer = window.setTimeout(async () => {
      const parameters = new URLSearchParams({ limit: "30" });
      if (trigger.query.trim()) parameters.set("q", trigger.query.trim().replace(/^\//, ""));
      try {
        const page = await api<SavedReplyPage>(`${savedRepliesPath(workspaceId)}?${parameters}`, { token, signal: controller.signal });
        if (!controller.signal.aborted) setLookup({ trigger, page, failed: false });
      } catch (error) {
        if (controller.signal.aborted) return;
        if (error instanceof ApiError && error.status === 401) expire();
        else setLookup({ trigger, failed: true });
      }
    }, 120);
    return () => {
      window.clearTimeout(timer);
      controller.abort();
    };
  }, [expire, token, trigger, workspaceId]);

  const panelMode = trigger?.mode;
  useEffect(() => {
    if (panelMode === "button") search.current?.focus();
  }, [panelMode]);

  useEffect(() => {
    if (!activeId) return;
    const element = document.getElementById(activeId);
    const container = element?.closest("ul");
    if (!element || !container) return;

    const option = element.getBoundingClientRect();
    const menu = container.getBoundingClientRect();
    if (option.top < menu.top) container.scrollTop += option.top - menu.top;
    if (option.bottom > menu.bottom) container.scrollTop += option.bottom - menu.bottom;
  }, [activeId]);

  useEffect(() => {
    if (!trigger) return;
    function outside(event: PointerEvent) {
      if (event.target instanceof Node &&
        !editor.current?.contains(event.target) && !panel.current?.contains(event.target) && !opener.current?.contains(event.target)) {
        setRequested(undefined);
      }
    }
    document.addEventListener("pointerdown", outside);
    return () => document.removeEventListener("pointerdown", outside);
  }, [trigger]);

  function synchronizeShortcut(field: HTMLTextAreaElement, draftChanged = false) {
    if (disabled || composing.current) return;
    const match = slashTrigger(field);
    if (!match) suppressed.current = undefined;
    const sameRange = match && suppressed.current?.start === match.start && suppressed.current?.end === match.end;
    setRequested((previous) => {
      if (previous?.mode === "button" && !draftChanged) return previous;
      if (!match || sameRange) return undefined;
      if (previous?.start === match.start && previous.end === match.end && previous.query === match.query) return previous;
      return { ...match, scope };
    });
  }

  function open() {
    const field = editor.current;
    if (!field || disabled) return;
    setActive(0);
    setRequested({ start: field.selectionStart, end: field.selectionEnd, mode: "button", query: "", scope });
  }

  function close() {
    if (trigger?.mode === "shortcut") suppressed.current = trigger;
    setRequested(undefined);
    editor.current?.focus();
  }

  function choose(item: SavedReply) {
    if (!trigger || disabled) return;
    const { start, end } = trigger;
    const next = draft.slice(0, start) + item.body + draft.slice(end);
    const offset = start + item.body.length;
    suppressed.current = undefined;
    setRequested(undefined);
    setDraft(next);
    window.requestAnimationFrame(() => {
      editor.current?.focus();
      editor.current?.setSelectionRange(offset, offset);
    });
  }

  function handleKeys(event: KeyboardEvent): boolean {
    if (!trigger || event.nativeEvent.isComposing || composing.current || event.metaKey || event.ctrlKey) return false;
    if (event.key === "Escape") {
      event.preventDefault();
      close();
      return true;
    }
    if (!items.length) return false;
    if (event.key === "ArrowDown" || event.key === "ArrowUp") {
      event.preventDefault();
      const next = highlighted + (event.key === "ArrowDown" ? 1 : -1);
      setActive((next + items.length) % items.length);
      return true;
    }
    if (event.key === "Enter") {
      event.preventDefault();
      choose(items[highlighted]);
      return true;
    }
    return false;
  }

  const collectionId = `${id}-results`;
  return {
    editorProps: {
      ref: editor,
      "aria-autocomplete": "list" as const,
      "aria-controls": trigger?.mode === "shortcut" ? collectionId : undefined,
      "aria-activedescendant": trigger?.mode === "shortcut" ? activeId : undefined,
      onChange(event: ChangeEvent<HTMLTextAreaElement>) {
        suppressed.current = undefined;
        setDraft(event.currentTarget.value);
        setActive(0);
        synchronizeShortcut(event.currentTarget, true);
      },
      onSelect(event: SyntheticEvent<HTMLTextAreaElement>) {
        synchronizeShortcut(event.currentTarget);
      },
      onCompositionStart() {
        composing.current = true;
      },
      onCompositionEnd(event: SyntheticEvent<HTMLTextAreaElement>) {
        composing.current = false;
        synchronizeShortcut(event.currentTarget);
      },
    },
    handleKeys,
    footerClassName: styles.footer,
    button: (
      <button ref={opener} className="secondary-button" type="button" data-testid="saved-reply-picker"
        aria-expanded={Boolean(trigger)} aria-controls={trigger ? id : undefined}
        disabled={disabled} onClick={trigger?.mode === "button" ? close : open}>
        <Bookmark size={15} aria-hidden="true" /> 저장 답변
      </button>
    ),
    menu: trigger && (
      <div ref={panel} id={id} className={styles.picker} data-testid="saved-reply-results"
        onKeyDown={(event) => { if (event.key === "Escape" && !event.defaultPrevented) close(); }}>
        {trigger.mode === "button" && <div className={styles.pickerSearch}>
          <label className="sr-only" htmlFor={`${id}-search`}>저장 답변 검색</label>
          <input ref={search} id={`${id}-search`} type="search" autoComplete="off" maxLength={120} value={trigger.query}
            placeholder="저장 답변 검색" aria-autocomplete="list" aria-controls={collectionId}
            aria-activedescendant={activeId}
            onKeyDown={(event) => {
              if (event.key === "Enter") event.preventDefault();
              handleKeys(event);
            }}
            onChange={(event) => {
              setActive(0);
              setRequested({ ...trigger, query: event.currentTarget.value });
            }} />
          <button type="button" className="icon-button" onClick={close} aria-label="저장 답변 닫기">
            <X size={16} aria-hidden="true" />
          </button>
        </div>}
        {!current && <p role="status">저장 답변을 불러오는 중입니다.</p>}
        {current?.failed && <p role="alert">
          저장 답변을 불러오지 못했습니다.{" "}
          <button type="button" className="secondary-button" onClick={() => setRequested({ ...trigger })}>다시 불러오기</button>
        </p>}
        {current?.page && !items.length && <p role="status">일치하는 저장 답변이 없습니다.</p>}
        <ul id={collectionId} role="listbox" aria-label="저장 답변" className={styles.results}>
          {items.map((item, index) => (
            <li key={item.id} role="presentation">
              <button id={`${id}-option-${item.id}`} role="option" aria-selected={highlighted === index}
                type="button" tabIndex={-1} data-testid={`saved-reply-option-${item.shortcut}`}
                onMouseDown={(event) => event.preventDefault()} onClick={() => choose(item)}>
                <strong>{item.name}</strong><code>/{item.shortcut}</code>
              </button>
            </li>
          ))}
        </ul>
        {current?.page?.next_cursor && <p role="status">이름이나 단축 코드를 더 입력해 결과를 좁혀 주세요.</p>}
      </div>
    ),
  };
}
