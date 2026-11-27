import { Archive, Bookmark, RefreshCw } from "lucide-react";
import { type FormEvent, useCallback, useId, useState } from "react";
import { api, ApiError } from "./api";
import { type SavedReply, type SavedReplyPage, savedRepliesPath } from "./saved-reply-picker";
import styles from "./saved-reply.module.css";
import { useInboxResource } from "./use-inbox-resource";

const MAX_BODY_LENGTH = 4_000;

export function SavedReplySettings({ workspaceId, token, expire }: {
  workspaceId: string;
  token: string;
  expire: () => void;
}) {
  const labelId = useId();
  const path = savedRepliesPath(workspaceId);
  const [editing, setEditing] = useState<SavedReply>();
  const [requestRevision, setRequestRevision] = useState(0);
  const [formRevision, setFormRevision] = useState(0);
  const [cursor, setCursor] = useState<string>();
  const [pending, setPending] = useState(false);
  const [notice, setNotice] = useState("");
  const [failure, setFailure] = useState("");
  const [conflicting, setConflicting] = useState<SavedReply>();

  const load = useCallback((signal: AbortSignal) => {
    const query = new URLSearchParams({ include_archived: "true" });
    if (cursor) query.set("cursor", cursor);
    return api<SavedReplyPage>(`${path}?${query}`, { token, signal });
  }, [cursor, path, token]);
  const records = useInboxResource(`${workspaceId}/${cursor ?? ""}`, requestRevision, load, expire);

  function refresh() {
    setCursor(undefined);
    setRequestRevision((value) => value + 1);
  }

  function select(reply?: SavedReply) {
    setEditing(reply);
    setConflicting(undefined);
    setFailure("");
    setNotice("");
    setFormRevision((value) => value + 1);
  }

  async function commit(fields: object, reply?: SavedReply) {
    if (pending) return;
    setPending(true);
    setFailure("");
    setNotice("");
    try {
      const url = reply ? `${path}/${reply.id}` : path;
      const data = reply ? { ...fields, version: reply.version } : fields;
      const result = await api<{ saved_reply: SavedReply }>(url, { token, method: reply ? "PATCH" : "POST", body: data });
      if (!reply || editing?.id === reply.id) select();
      refresh();
      setNotice(result.saved_reply.archived_at ? "저장 답변을 보관했습니다." : "저장 답변을 저장했습니다.");
    } catch (error) {
      if (error instanceof ApiError && error.status === 401) {
        expire();
      } else if (error instanceof ApiError && error.status === 409) {
        setConflicting(reply);
        setFailure(reply
          ? "다른 변경이 있거나 단축 코드가 이미 사용 중입니다. 현재 문구를 확인해 주세요."
          : "이미 사용 중인 단축 코드입니다.");
      } else {
        setFailure("저장 답변을 처리하지 못했습니다. 이름과 단축 코드, 본문 길이를 확인해 주세요.");
      }
    } finally {
      setPending(false);
    }
  }

  async function loadCurrent(reply: SavedReply) {
    setPending(true);
    setFailure("");
    try {
      const { saved_reply: current } = await api<{ saved_reply: SavedReply }>(`${path}/${reply.id}`, { token });
      if (current.archived_at) {
        select();
        setNotice("다른 관리자가 이 답변을 보관했습니다.");
      } else if (current.version === reply.version) {
        setConflicting(undefined);
        setFailure("이 단축 코드는 이미 사용 중입니다. 다른 코드를 입력해 주세요.");
      } else {
        select(current);
        setNotice("최신 저장 답변을 불러왔습니다.");
      }
      refresh();
    } catch (error) {
      if (error instanceof ApiError && error.status === 401) expire();
      else setFailure("최신 저장 답변을 불러오지 못했습니다.");
    } finally {
      setPending(false);
    }
  }

  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const data = new FormData(event.currentTarget);
    const name = String(data.get("name") ?? "");
    const shortcut = String(data.get("shortcut") ?? "");
    const body = String(data.get("body") ?? "");
    if (!name.trim() || !/^[A-Za-z0-9_-]{1,64}$/.test(shortcut.trim()) || !body.trim() || Array.from(body).length > MAX_BODY_LENGTH) {
      setFailure("이름과 단축 코드, 본문을 확인해 주세요. 코드는 영문, 숫자, 하이픈, 밑줄을 쓸 수 있습니다.");
      return;
    }
    void commit({ name, shortcut, body }, editing);
  }

  return (
    <section className="channel-card" aria-labelledby={`${labelId}-heading`}>
      <div className="settings-heading">
        <h2 id={`${labelId}-heading`}>저장 답변</h2>
        <button className="icon-button" type="button" aria-label="저장 답변 새로고침" onClick={refresh}>
          <RefreshCw size={16} aria-hidden="true" />
        </button>
      </div>
      <form key={formRevision} onSubmit={submit}>
        <label htmlFor={`${labelId}-name`}>답변 이름</label>
        <input id={`${labelId}-name`} data-testid="saved-reply-name" name="name" defaultValue={editing?.name}
          maxLength={120} readOnly={pending} required />
        <label htmlFor={`${labelId}-shortcut`}>단축 코드</label>
        <input id={`${labelId}-shortcut`} data-testid="saved-reply-shortcut" name="shortcut" defaultValue={editing?.shortcut}
          maxLength={64} autoCapitalize="none" autoComplete="off" spellCheck={false} readOnly={pending} required />
        <label htmlFor={`${labelId}-body`}>답변 본문</label>
        <textarea id={`${labelId}-body`} data-testid="saved-reply-template" name="body" defaultValue={editing?.body}
          readOnly={pending} rows={4} required />
        <div className={styles.formActions}>
          <button type="submit" className="primary-button" data-testid="saved-reply-save" disabled={pending}>
            <Bookmark size={15} aria-hidden="true" />{editing ? "수정 저장" : "저장 답변 만들기"}
          </button>
          {editing && <button type="button" className="secondary-button" onClick={() => select()} disabled={pending}>수정 취소</button>}
        </div>
      </form>
      {notice && <p className="channel-notice" role="status">{notice}</p>}
      {failure && <p className="form-error" role="alert">{failure}</p>}
      {conflicting && <button type="button" className="secondary-button" disabled={pending} onClick={() => void loadCurrent(conflicting)}>
        최신 내용 확인
      </button>}
      {records.loading && <p className="field-hint" role="status">저장 답변 목록을 불러오는 중입니다.</p>}
      {records.failed && <p className="form-error" role="alert">저장 답변 목록을 불러오지 못했습니다.</p>}
      {records.value?.saved_replies.length === 0 && <p className="field-hint">아직 저장 답변이 없습니다.</p>}
      <ul className={styles.managementList} aria-label="저장 답변 관리 목록">
        {records.value?.saved_replies.map((reply) => (
          <li key={reply.id} data-testid={`saved-reply-managed-${reply.shortcut}`}>
            <div><strong>{reply.name}</strong><code>/{reply.shortcut}</code></div>
            {reply.archived_at ? <span className={styles.status}>보관됨</span> : (
              <div className={styles.recordActions}>
                <button type="button" className="secondary-button" disabled={pending} onClick={() => select(reply)}>수정</button>
                <button type="button" className="secondary-button" disabled={pending} onClick={() => void commit({ archived: true }, reply)}>
                  <Archive size={14} aria-hidden="true" /> 보관
                </button>
              </div>
            )}
          </li>
        ))}
      </ul>
      <div className={styles.pageActions}>
        {cursor && <button type="button" className="secondary-button" onClick={refresh}>첫 페이지</button>}
        {records.value?.next_cursor && <button type="button" className="secondary-button"
          onClick={() => setCursor(records.value?.next_cursor ?? undefined)}>다음 페이지</button>}
      </div>
    </section>
  );
}
