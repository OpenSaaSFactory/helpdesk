import { Phone, RefreshCw, Send } from "lucide-react";
import { type FormEvent, useCallback, useRef, useState } from "react";
import { ApiError, api, collection, newMessageId } from "./api";
import { useInboxResource } from "./use-inbox-resource";

type ChannelAction = {
  id: string;
  request_id: string;
  kind: "sms" | "call";
  to: string;
  status: string;
  provider_id: string | null;
  created_at: string;
};

type ChannelEvent = {
  id: string;
  kind: string;
  status: string;
  direction: string;
  from: string | null;
  to: string | null;
  occurred_at: string;
  body?: string;
};

const dateFormat = new Intl.DateTimeFormat("ko-KR", {
  month: "numeric", day: "numeric", hour: "numeric", minute: "2-digit",
});

function statusLabel(status: string) {
  const labels: Record<string, string> = {
    dispatching: "요청 처리 중",
    accepted: "공급자 접수",
    rejected: "공급자 거부",
    unknown: "결과 확인 필요",
    delivered: "전달 완료",
    received: "수신",
    failed: "실패",
    completed: "완료",
  };
  return labels[status] ?? status;
}

function channelLabel(kind: string) {
  if (kind === "sms") return "문자";
  if (kind === "call") return "전화";
  return kind;
}

export function channelPath(workspaceId: string) {
  return `/workspaces/${encodeURIComponent(workspaceId)}/channel`;
}

export function ChannelPanel({ token, workspaceId, expire }: {
  token: string;
  workspaceId: string;
  expire: () => void;
}) {
  const path = channelPath(workspaceId);
  const [revision, setRevision] = useState(0);
  const [kind, setKind] = useState<"sms" | "call">("sms");
  const [busy, setBusy] = useState(false);
  const [notice, setNotice] = useState("");
  const [error, setError] = useState("");
  const inFlight = useRef(false);
  const lastAttempt = useRef<{ signature: string; id: string } | null>(null);

  const loadActions = useCallback((signal: AbortSignal) =>
    collection<"actions", ChannelAction>(path + "/actions", "actions", token, signal),
  [path, token]);
  const loadEvents = useCallback((signal: AbortSignal) =>
    collection<"events", ChannelEvent>(path + "/events", "events", token, signal),
  [path, token]);
  const actions = useInboxResource(workspaceId, revision, loadActions, expire);
  const events = useInboxResource(workspaceId, revision, loadEvents, expire);

  function refresh() {
    setRevision((value) => value + 1);
  }

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (inFlight.current) return;
    const form = event.currentTarget;
    const data = new FormData(form);
    const to = String(data.get("to") ?? "").trim();
    const body = kind === "sms" ? String(data.get("body") ?? "") : undefined;
    if (!to || (kind === "sms" && !body?.trim())) {
      setError("수신 번호와 문자 내용을 확인해 주세요.");
      return;
    }
    const fields = { kind, to, body };
    const signature = JSON.stringify(fields);
    const id = lastAttempt.current?.signature === signature ? lastAttempt.current.id : newMessageId();
    lastAttempt.current = { signature, id };
    inFlight.current = true;
    setBusy(true);
    setError("");
    setNotice("");

    try {
      const { action } = await api<{ action: ChannelAction }>(path + "/actions", {
        token, method: "POST", body: { ...fields, request_id: id },
      });
      setNotice(statusLabel(action.status));
      if (action.status === "accepted" || action.status === "rejected") {
        lastAttempt.current = null;
        form.reset();
      }
      refresh();
    } catch (error) {
      if (error instanceof ApiError && error.status === 401) {
        expire();
      } else if (error instanceof ApiError && error.status === 409) {
        lastAttempt.current = null;
        setError("요청 ID가 충돌했습니다. 내용을 확인하고 다시 요청해 주세요.");
      } else if (error instanceof ApiError && error.status === 422) {
        setError("수신 번호와 문자 형식을 확인해 주세요.");
      } else if (error instanceof ApiError && (error.status === 403 || error.status === 404)) {
        setError("이 워크스페이스에서 외부 채널을 사용할 수 없습니다.");
      } else {
        setError("요청 상태를 확인할 수 없습니다. 다시 시도하면 동일한 요청 ID를 사용합니다.");
      }
    } finally {
      inFlight.current = false;
      setBusy(false);
    }
  }

  return (
    <section className="channel-panel" aria-label="외부 채널">
      <section className="channel-card" aria-labelledby="channel-request">
        <h2 id="channel-request">외부 채널 발신</h2>
        <form onSubmit={submit}>
          <fieldset>
            <legend>채널</legend>
            <label><input type="radio" name="channel-kind" checked={kind === "sms"} disabled={busy}
              onChange={() => setKind("sms")} /> 문자</label>
            <label><input type="radio" name="channel-kind" checked={kind === "call"} disabled={busy}
              onChange={() => setKind("call")} /> 전화</label>
          </fieldset>
          <label htmlFor="channel-recipient">수신 번호</label>
          <input id="channel-recipient" name="to" type="tel" autoComplete="tel" required disabled={busy}
            placeholder="+821012345678" data-testid="channel-recipient" />
          {kind === "sms" && <>
            <label htmlFor="channel-body">문자 내용</label>
            <textarea id="channel-body" name="body" rows={4} required disabled={busy} data-testid="channel-body" />
          </>}
          {error && <p className="form-error" role="alert">{error}</p>}
          {notice && <p className="channel-notice" role="status">{notice}</p>}
          <button type="submit" className="primary-button" data-testid="channel-send" disabled={busy}>
            {kind === "sms" ? <Send size={16} /> : <Phone size={16} />}
            {busy ? "요청 중" : kind === "sms" ? "문자 보내기" : "전화 발신"}
          </button>
        </form>
      </section>

      <div className="channel-card channel-history">
        <header>
          <div>
            <h2>연동 기록</h2>
            <p>공급자 접수와 실제 전달 결과를 구분합니다.</p>
          </div>
          <button className="icon-button" type="button" onClick={refresh} aria-label="연동 기록 새로고침">
            <RefreshCw size={17} />
          </button>
        </header>
        {(actions.failed || events.failed) && <p className="form-error" role="alert">일부 기록을 불러오지 못했습니다.</p>}
        <h3>발신 요청</h3>
        {actions.loading && <p role="status">발신 요청을 불러오는 중입니다.</p>}
        {actions.value?.length === 0 && <p>발신 요청이 없습니다.</p>}
        <ul>
          {actions.value?.slice().reverse().map((action) => (
            <li key={action.id}>
              <div><strong>{channelLabel(action.kind)} · {action.to}</strong><span>{statusLabel(action.status)}</span></div>
              <time dateTime={action.created_at}>{dateFormat.format(new Date(action.created_at))}</time>
            </li>
          ))}
        </ul>
        <h3>수신 및 상태 이벤트</h3>
        {events.loading && <p role="status">이벤트를 불러오는 중입니다.</p>}
        {events.value?.length === 0 && <p>이벤트가 없습니다.</p>}
        <ul>
          {events.value?.slice().reverse().map((event) => (
            <li key={event.id}>
              <div>
                <strong>{channelLabel(event.kind)} · {event.direction === "inbound" ? "수신" : "발신"}</strong>
                <span>{[event.from, event.to].filter(Boolean).join(" → ")} · {statusLabel(event.status)}</span>
                {event.body && <span className="channel-event-body">{event.body}</span>}
              </div>
              <time dateTime={event.occurred_at}>{dateFormat.format(new Date(event.occurred_at))}</time>
            </li>
          ))}
        </ul>
      </div>
    </section>
  );
}
