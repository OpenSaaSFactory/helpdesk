import { Bell, Check, ChevronRight, RefreshCw } from "lucide-react";
import { useCallback, useState } from "react";
import type { useAgentBrowserPush } from "./agent-browser-push";
import { api, ApiError } from "./api";
import { useInboxPages } from "./use-inbox-pages";

const labels = {
  conversation_started: "새 문의",
  conversation_reopened: "다시 열린 문의",
  customer_message: "새 고객 메시지",
  conversation_assigned: "담당 상담 배정",
  conversation_mentioned: "내부 메모에 멘션됨",
  conversation_routed: "팀 대기열에 들어온 상담",
  conversation_unsnoozed: "보류 시간이 지난 상담",
};
const dateTime = new Intl.DateTimeFormat("ko-KR", { dateStyle: "medium", timeStyle: "short" });

export type AgentNotification = {
  id: string;
  conversation_id: string;
  type: keyof typeof labels;
  created_at: string;
  read_at: string | null;
  timeline_entry_id?: string | null;
};

export function agentNotificationsPath(workspaceId: string) {
  return `/workspaces/${encodeURIComponent(workspaceId)}/notifications`;
}

export function useAgentNotifications(workspaceId: string, token: string, revision: number, expire: () => void) {
  const load = useCallback(async (cursor: string | undefined, signal: AbortSignal) => {
    const query = new URLSearchParams({ limit: "30" });
    if (cursor) query.set("after", cursor);
    const page = await api<{ notifications: AgentNotification[]; next_cursor: string | null; unread_count: number }>(
      agentNotificationsPath(workspaceId) + "?" + query, { token, signal },
    );
    return { items: page.notifications, cursor: page.next_cursor, unreadCount: page.unread_count };
  }, [workspaceId, token]);
  return useInboxPages(workspaceId, revision, load, expire);
}

export function NotificationsPanel({ workspaceId, token, notifications, push, refresh, expire, openConversation, notice }: {
  workspaceId: string;
  token: string;
  notifications: ReturnType<typeof useAgentNotifications>;
  push: ReturnType<typeof useAgentBrowserPush>;
  refresh: () => void;
  expire: () => void;
  openConversation: (id: string, noteId?: string | null) => void;
  notice: string;
}) {
  const [pending, setPending] = useState("");
  const [error, setError] = useState("");

  async function act(alert: AgentNotification, open: boolean) {
    if (pending) return;
    if (open && alert.read_at) {
      openConversation(alert.conversation_id, alert.timeline_entry_id);
      return;
    }
    setPending(alert.id);
    setError("");
    try {
      const { notification } = await api<{ notification: AgentNotification }>(
        agentNotificationsPath(workspaceId) + "/" + encodeURIComponent(alert.id), { token, method: "PATCH" },
      );
      if (open) openConversation(notification.conversation_id, notification.timeline_entry_id);
      refresh();
    } catch (error) {
      if (error instanceof ApiError && error.status === 401) expire();
      else setError("알림을 확인하지 못했습니다. 다시 시도해 주세요.");
    } finally {
      setPending("");
    }
  }

  let pushStatus = "이 브라우저에 상담 알림을 표시합니다.";
  if (push.configured === false) pushStatus = "이 설치에서 브라우저 알림을 사용하려면 서버 설정이 필요합니다.";
  else if (push.configured && !push.supported) pushStatus = "현재 환경은 브라우저 알림을 지원하지 않습니다.";
  else if (push.blocked) pushStatus = "브라우저의 사이트 설정에서 알림 권한을 허용해 주세요.";
  else if (push.enabled) pushStatus = "이 브라우저에서 상담 알림을 받고 있습니다.";

  return (
    <div className="notifications-panel">
      <section className="channel-card notification-center" aria-labelledby="notification-center-title">
        <header className="notifications-heading">
          <div>
            <h2 id="notification-center-title">상담원 알림</h2>
            <p role="status" aria-atomic="true">
              {notifications.unreadCount === undefined ? "" :
                `미확인 알림 ${notifications.unreadCount.toLocaleString("ko-KR")}건`}
            </p>
          </div>
          <button type="button" className="icon-button" onClick={refresh} aria-label="알림함 새로고침" title="새로고침">
            <RefreshCw size={17} aria-hidden="true" />
          </button>
        </header>
        {(error || notice || notifications.failed) && (
          <p role="alert" className="form-error">{error || notice || "알림함을 불러오지 못했습니다. 다시 시도해 주세요."}</p>
        )}
        {notifications.loading && <p className="list-notice" role="status">알림을 불러오는 중입니다.</p>}
        {!notifications.loading && !notifications.failed && notifications.items.length === 0 && (
          <div className="notifications-empty">
            <Bell size={26} aria-hidden="true" />
            <p>아직 받은 알림이 없습니다.</p>
          </div>
        )}
        <ul data-testid="agent-notification-list" className="notification-items">
          {notifications.items.map((notification) => (
            <li key={notification.id} className="notification-item" data-confirmed={Boolean(notification.read_at)}>
              <button type="button" className="notification-open" data-testid={`agent-notification-${notification.id}`}
                disabled={Boolean(pending)} onClick={() => void act(notification, true)}>
                <span>
                  <strong>{labels[notification.type] ?? "상담 알림"}</strong>
                  <time dateTime={notification.created_at}>{dateTime.format(new Date(notification.created_at))}</time>
                </span>
                {!notification.read_at && <span className="notification-new">미확인</span>}
                <ChevronRight size={17} aria-hidden="true" />
              </button>
              {!notification.read_at && (
                <button className="icon-button notification-confirm" type="button"
                  data-testid={`notification-mark-read-${notification.id}`}
                  aria-label={`${labels[notification.type] ?? "상담 알림"} 확인 처리`} title="확인 처리"
                  disabled={Boolean(pending)} onClick={() => void act(notification, false)}>
                  <Check size={18} aria-hidden="true" />
                </button>
              )}
            </li>
          ))}
        </ul>
        {notifications.failedMore && <p className="form-error" role="alert">다음 알림을 불러오지 못했습니다.</p>}
        {notifications.canLoadMore && (
          <button className="secondary-button inbox-load-more" type="button" data-testid="notification-load-more"
            disabled={notifications.loadingMore} onClick={() => void notifications.loadMore()}>
            {notifications.loadingMore ? "불러오는 중" : "알림 더 보기"}
          </button>
        )}
      </section>
      <section className="channel-card browser-notifications" aria-labelledby="browser-notifications-title">
        <h2 id="browser-notifications-title">브라우저 알림</h2>
        <p role="status">{pushStatus}</p>
        {push.error && <p className="form-error" role="alert">{push.error}</p>}
        {push.canDisable ? (
          <button type="button" className="secondary-button" disabled={push.busy} data-testid="agent-disable-push"
            onClick={() => void push.disable()}>브라우저 알림 끄기</button>
        ) : push.configured && push.supported && !push.blocked ? (
          <button type="button" className="secondary-button" disabled={push.busy} data-testid="agent-enable-push"
            onClick={() => void push.enable()}>브라우저 알림 켜기</button>
        ) : null}
      </section>
    </div>
  );
}
