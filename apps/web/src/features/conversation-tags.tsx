import { Plus, RefreshCw, Search, Tag, X } from "lucide-react";
import { type FormEvent, useCallback, useId, useState } from "react";
import { api, ApiError, type ConversationTag } from "./api";
import styles from "./conversation-tags.module.css";
import { useInboxResource } from "./use-inbox-resource";

const EMPTY_TAGS: ConversationTag[] = [];

function tagsPath(workspaceId: string) {
  return `/workspaces/${encodeURIComponent(workspaceId)}/tags`;
}

export function useConversationTags(workspaceId: string, token: string, revision: number, expire: () => void) {
  const load = useCallback(async (signal: AbortSignal) =>
    (await api<{ tags: ConversationTag[] }>(tagsPath(workspaceId), { token, signal })).tags,
  [workspaceId, token]);
  return useInboxResource(workspaceId, revision, load, expire);
}

export function TagBadges({ tags }: { tags?: ConversationTag[] }) {
  if (!tags?.length) return null;

  return <span className={styles.badges}>{tags.map((tag) => (
    <span key={tag.id} className={styles.badge} data-archived={tag.archived || undefined}>{tag.name}</span>
  ))}</span>;
}

export function ConversationSearchFilters({ search, selectedIds, tags, failed, onSearch, onSelect, onRefresh }: {
  search: string;
  selectedIds: string[];
  tags?: ConversationTag[];
  failed: boolean;
  onSearch: (value: string) => void;
  onSelect: (ids: string[]) => void;
  onRefresh: () => void;
}) {
  const id = useId();
  const [draft, setDraft] = useState({ value: search, source: search });
  const value = draft.source === search ? draft.value : search;
  const [tagFilter, setTagFilter] = useState("");
  const normalized = value.normalize("NFC").trim();
  const length = Array.from(normalized).length;
  const tooShort = length === 1;
  const tooLong = length > 120;
  const matchingTags = (tags ?? EMPTY_TAGS).filter((tag) => tag.name.toLowerCase().includes(tagFilter.normalize("NFC").trim().toLowerCase()));

  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!tooShort && !tooLong) onSearch(normalized);
  }

  return (
    <div className={styles.filters}>
      <form onSubmit={submit} role="search" aria-label="상담 검색">
        <label className="sr-only" htmlFor={id}>고객 이름 또는 메시지</label>
        <div className={styles.searchBar}>
          <input id={id} type="search" value={value} autoComplete="off" placeholder="고객 이름 또는 메시지"
            data-testid="conversation-search" aria-describedby={tooShort || tooLong ? `${id}-error` : undefined}
            onChange={(event) => {
              const next = event.currentTarget.value;
              if (!next && search) onSearch("");
              setDraft({ value: next, source: next ? search : "" });
            }} />
          <button type="submit" className="secondary-button" aria-label="상담 검색 실행" disabled={tooShort || tooLong}
            data-testid="conversation-search-run"><Search size={16} aria-hidden="true" /></button>
        </div>
        {(tooShort || tooLong) && <p className="field-hint" id={`${id}-error`} role="status">검색어는 2~120자로 입력해 주세요.</p>}
      </form>
      <details className={styles.filterTags}>
        <summary><Tag size={14} aria-hidden="true" /> 태그{selectedIds.length > 0 ? ` ${selectedIds.length}개` : ""}</summary>
        {failed ? <button type="button" className="secondary-button" onClick={onRefresh}>태그 다시 불러오기</button> : <>
          <label className="sr-only" htmlFor={`${id}-tag`}>검색할 태그 이름</label>
          <input id={`${id}-tag`} type="search" value={tagFilter} placeholder="태그 이름" autoComplete="off"
            onChange={(event) => setTagFilter(event.currentTarget.value)} />
          <ul className={styles.options}>
            {matchingTags.map((tag) => <li key={tag.id}>
              <label>
                <input type="checkbox" checked={selectedIds.includes(tag.id)} data-testid={`tag-filter-${tag.id}`}
                  onChange={(event) => onSelect(event.currentTarget.checked
                    ? [...selectedIds, tag.id] : selectedIds.filter((id) => id !== tag.id))} />
                <span>{tag.name}{tag.archived ? " (보관됨)" : ""}</span>
              </label>
            </li>)}
            {tags && matchingTags.length === 0 && <li className="field-hint">일치하는 태그가 없습니다.</li>}
          </ul>
        </>}
      </details>
    </div>
  );
}

export function ConversationTagPicker({ path, token, catalog, tags, refresh, expire }: {
  path: string;
  token: string;
  catalog?: ConversationTag[];
  tags?: ConversationTag[];
  refresh: () => void;
  expire: () => void;
}) {
  const id = useId();
  const [query, setQuery] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const active = tags ?? EMPTY_TAGS;
  const needle = query.normalize("NFC").trim().toLowerCase();
  const available = (catalog ?? EMPTY_TAGS).filter((tag) =>
    !tag.archived && !active.some(({ id: tagId }) => tagId === tag.id) && tag.name.toLowerCase().includes(needle));

  async function change(tag: ConversationTag, method: "PUT" | "DELETE") {
    if (busy) return;

    setError("");
    setBusy(true);
    try {
      await api(`${path}/tags/${encodeURIComponent(tag.id)}`, { token, method });
      refresh();
    } catch (failure) {
      if (failure instanceof ApiError && failure.status === 401) expire();
      else setError("태그를 변경하지 못했습니다. 최신 태그 목록을 확인해 주세요.");
    } finally {
      setBusy(false);
    }
  }

  return (
    <section className="customer-card" aria-label="상담 태그">
      <h3>상담 태그</h3>
      {active.length > 0 && <ul className={`${styles.badges} ${styles.active}`} aria-label="붙은 태그">
        {active.map((tag) => <li key={tag.id} className={styles.badge} data-archived={tag.archived || undefined}>
          <span title={tag.archived ? "보관된 태그" : undefined}>{tag.name}</span>
          <button type="button" aria-label={`${tag.name} 태그 떼기`} disabled={busy} onClick={() => void change(tag, "DELETE")}
            data-testid={`tag-remove-${tag.id}`}><X size={13} aria-hidden="true" /></button>
        </li>)}
      </ul>}
      <details className={styles.assignment}>
        <summary><Plus size={14} aria-hidden="true" /> 태그 붙이기</summary>
        <label className="sr-only" htmlFor={id}>붙일 태그 검색</label>
        <input id={id} type="search" autoComplete="off" value={query} placeholder="태그 이름"
          onChange={(event) => setQuery(event.currentTarget.value)} />
        <ul className={styles.options}>
          {available.map((tag) => <li key={tag.id}>
            <button type="button" disabled={busy} onClick={() => void change(tag, "PUT")} data-testid={`tag-add-${tag.id}`}>
              {tag.name}
            </button>
          </li>)}
          {catalog && !available.length && <li className="field-hint">붙일 태그가 없습니다.</li>}
        </ul>
      </details>
      {error && <p className="field-hint" role="alert">{error}</p>}
    </section>
  );
}

export function ConversationTagSettings({ workspaceId, token, expire }: {
  workspaceId: string;
  token: string;
  expire: () => void;
}) {
  const id = useId();
  const [revision, setRevision] = useState(0);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [draft, setDraft] = useState("");
  const [editing, setEditing] = useState<ConversationTag>();
  const tags = useConversationTags(workspaceId, token, revision, expire);

  async function write(method: "POST" | "PATCH", tagId: string | undefined, body: { name?: string; archived?: true }) {
    if (busy) return;

    setBusy(true);
    setError("");
    try {
      await api(tagsPath(workspaceId) + (tagId ? `/${encodeURIComponent(tagId)}` : ""), { token, method, body });
      setRevision((value) => value + 1);
      setEditing(undefined);
      setDraft("");
    } catch (failure) {
      if (failure instanceof ApiError && failure.status === 401) expire();
      else setError(failure instanceof ApiError && failure.status === 409
        ? "같은 이름의 태그가 이미 있습니다." : "태그를 저장하지 못했습니다. 이름을 확인하고 다시 시도해 주세요.");
    } finally {
      setBusy(false);
    }
  }

  return (
    <section className="channel-card" aria-labelledby={`${id}-heading`}>
      <div className="settings-heading">
        <h2 id={`${id}-heading`}>상담 태그</h2>
        <button className="icon-button" type="button" aria-label="태그 목록 새로고침" onClick={() => setRevision((value) => value + 1)}>
          <RefreshCw size={16} aria-hidden="true" />
        </button>
      </div>
      <form onSubmit={(event) => {
        event.preventDefault();
        const name = draft.trim();
        if (name) void write(editing ? "PATCH" : "POST", editing?.id, { name });
      }}>
        <label htmlFor={id}>{editing ? "태그 이름 수정" : "새 태그 이름"}</label>
        <input id={id} value={draft} data-testid="tag-name" maxLength={128} required
          onChange={(event) => setDraft(event.currentTarget.value)} />
        <div className={styles.actions}>
          <button type="submit" className="primary-button" data-testid="tag-save" disabled={busy}>
            {editing ? "이름 저장" : "태그 만들기"}
          </button>
          {editing && <button type="button" className="secondary-button" disabled={busy} onClick={() => {
            setDraft("");
            setEditing(undefined);
            setError("");
          }}>수정 취소</button>}
        </div>
      </form>
      {error && <p className="form-error" role="alert">{error}</p>}
      {tags.loading && <p className="field-hint" role="status">태그 목록을 불러오는 중입니다.</p>}
      {tags.failed && <p className="form-error" role="alert">태그 목록을 불러오지 못했습니다.</p>}
      <ul className="settings-list invitation-list" aria-label="태그 목록">
        {tags.value?.map((tag) => <li key={tag.id} data-testid={`catalog-tag-${tag.id}`}>
          <strong>{tag.name}{tag.archived && <span className="field-hint"> · 보관됨</span>}</strong>
          <span className={styles.actions}>
            <button className="secondary-button" type="button" disabled={busy}
              data-testid={`tag-edit-${tag.id}`} onClick={() => { setEditing(tag); setDraft(tag.name); setError(""); }}>이름 수정</button>
            {!tag.archived && <button className="secondary-button" type="button" disabled={busy}
              data-testid={`tag-archive-${tag.id}`} onClick={() => void write("PATCH", tag.id, { archived: true })}>보관</button>}
          </span>
        </li>)}
      </ul>
    </section>
  );
}
