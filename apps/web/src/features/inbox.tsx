import { Bell, ChevronDown, ChevronRight, Inbox as InboxIcon, LogOut, MessageCircle, Radio, RefreshCw, Settings } from "lucide-react";
import { useCallback, useEffect, useRef, useState } from "react";
import { useAgentBrowserPush } from "./agent-browser-push";
import { api, ApiError, type Conversation, conversationPath, type Member, type Workspace } from "./api";
import { HelpdeskBrand } from "./brand";
import { ChannelPanel, channelPath } from "./channel-panel";
import { ConversationDetail, visitorLabel } from "./conversation-detail";
import { ConversationSearchFilters, TagBadges, useConversationTags } from "./conversation-tags";
import type { TimelineLink } from "./conversation-timeline";
import { type AgentNotification, agentNotificationsPath, NotificationsPanel, useAgentNotifications } from "./notifications-panel";
import { useInboxPages } from "./use-inbox-pages";
import { useTeamCatalog } from "./team-routing";
import { useInboxResource } from "./use-inbox-resource";
import { type ConnectionState, useInboxStream } from "./use-inbox-stream";
import { WorkspaceSettings } from "./workspace-settings";

type Status = "all" | "open" | "snoozed" | "resolved";
type Scope = "all" | "mine" | "unassigned";
type View = "inbox" | "channel" | "settings" | "notifications";
const STATUSES: { key: Status; label: string }[] = [
  { key: "all", label: "모든 상태" },
  { key: "open", label: "진행 중" },
  { key: "snoozed", label: "보류" },
  { key: "resolved", label: "종료" },
];
const SCOPES: { key: Scope; label: string }[] = [
  { key: "all", label: "전체" },
  { key: "mine", label: "내 담당" },
  { key: "unassigned", label: "미배정" },
];

const shortDate = new Intl.DateTimeFormat("ko-KR", { month: "numeric", day: "numeric" });
const shortTime = new Intl.DateTimeFormat("ko-KR", { hour: "numeric", minute: "2-digit" });

function formatActivity(value: string) {
  const date = new Date(value);
  return date.toDateString() === new Date().toDateString() ? shortTime.format(date) : shortDate.format(date);
}

function StatusLabel({ connection }: { connection: ConnectionState }) {
  const labels = { connecting: "연결 중", connected: "실시간 연결", reconnecting: "다시 연결 중" };
  return (
    <span className={`connection ${connection}`} role="status" data-testid="agent-connection">
      <i aria-hidden="true" />{labels[connection]}
    </span>
  );
}

export function Inbox({ token, email, initialWorkspaceId, startInSettings, expire, signOut, signingOut }: {
  token: string;
  email: string;
  initialWorkspaceId?: string;
  startInSettings: boolean;
  expire: () => void;
  signOut: () => void;
  signingOut: boolean;
}) {
  const [requestedWorkspace, setRequestedWorkspace] = useState(initialWorkspaceId ?? "");
  const [selectedId, setSelectedId] = useState("");
  const [timelineLink, setTimelineLink] = useState<TimelineLink>();
  const [search, setSearch] = useState("");
  const [tagIds, setTagIds] = useState<string[]>([]);
  const [status, setStatus] = useState<Status>("all");
  const [scope, setScope] = useState<Scope>("all");
  const [unreadOnly, setUnreadOnly] = useState(false);
  const [teamFilter, setTeamFilter] = useState("");
  const [mobileDetail, setMobileDetail] = useState(false);
  const [requestedView, setRequestedView] = useState<View>(startInSettings ? "settings" : "inbox");
  const [revision, setRevision] = useState(0);
  const [incomingNotification, setIncomingNotification] = useState<{ id: string; workspaceId: string }>();
  const [notificationNotice, setNotificationNotice] = useState("");
  const focusDetail = useRef("");
  const refresh = useCallback(() => setRevision((value) => value + 1), []);

  const loadWorkspaces = useCallback(async (signal: AbortSignal) => {
    return (await api<{ workspaces: Workspace[] }>("/agent/workspaces", { token, signal })).workspaces;
  }, [token]);
  const workspaces = useInboxResource(token, revision, loadWorkspaces, expire);
  const workspace = workspaces.value?.find((item) => item.id === requestedWorkspace) ?? workspaces.value?.[0];
  const workspaceId = workspace?.id ?? "";
  const connection = useInboxStream(token, workspaceId, refresh);
  const teamCatalog = useTeamCatalog(workspaceId, token, revision, expire);
  const loadChannelAccess = useCallback(async (signal: AbortSignal) => {
    try {
      await api(channelPath(workspaceId) + "/actions?limit=1", { token, signal });
      return true;
    } catch (error) {
      if (error instanceof ApiError && error.status === 404) return false;
      throw error;
    }
  }, [workspaceId, token]);
  const canManageWorkspace = workspace?.role === "admin";
  const channelAccess = useInboxResource(canManageWorkspace ? workspaceId : "", 0, loadChannelAccess, expire);
  const showChannel = Boolean(channelAccess.value && requestedView === "channel");
  const showSettings = canManageWorkspace && requestedView === "settings";
  const showNotifications = requestedView === "notifications";
  const showInbox = !showSettings && !showChannel && !showNotifications;
  const tags = useConversationTags(showInbox ? workspaceId : "", token, revision, expire);

  const loadConversations = useCallback(async (cursor: string | undefined, signal: AbortSignal) => {
    const query = new URLSearchParams({ view: scope, limit: "30" });
    if (status !== "all") query.set("status", status);
    if (teamFilter) query.set("team_id", teamFilter);
    if (unreadOnly) query.set("unread", "true");
    if (cursor) query.set("cursor", cursor);
    type Page = { conversations: Conversation[]; next_cursor: string | null; unread_conversation_count: number };
    const path = conversationPath(workspaceId);
    const page = search || tagIds.length ? await api<Page>(`${path}/search?limit=30`, {
      token, signal, method: "POST",
      body: { view: scope, status: query.get("status") ?? undefined, team_id: query.get("team_id") ?? undefined,
        unread: unreadOnly, cursor, search_query: search, tag_ids: tagIds },
    }) : await api<Page>(`${path}?${query}`, { token, signal });
    return { items: page.conversations, cursor: page.next_cursor, unreadCount: page.unread_conversation_count };
  }, [workspaceId, scope, status, unreadOnly, teamFilter, token, search, tagIds]);
  const conversations = useInboxPages(
    workspaceId ? JSON.stringify([workspaceId, scope, status, unreadOnly, teamFilter, search, tagIds]) : "", revision, loadConversations, expire,
  );
  const notifications = useAgentNotifications(workspaceId, token, revision, expire);
  const push = useAgentBrowserPush(token, email, expire);

  const loadSelected = useCallback(async (signal: AbortSignal) => {
    return (await api<{ conversation: Conversation }>(conversationPath(workspaceId, selectedId), { token, signal })).conversation;
  }, [workspaceId, selectedId, token]);
  const explicitSelection = useInboxResource(
    showInbox && workspaceId && selectedId ? `${workspaceId}/${selectedId}` : "", revision, loadSelected, expire,
  );

  const loadMembers = useCallback(async (signal: AbortSignal) => {
    const members = await api<{ members: Member[] }>(
      `/workspaces/${encodeURIComponent(workspaceId)}/members`,
      { token, signal },
    );
    return members.members;
  }, [workspaceId, token]);
  const members = useInboxResource(workspaceId, revision, loadMembers, expire);

  const visible = conversations.items;
  const selected = selectedId
    ? explicitSelection.failed ? undefined : explicitSelection.value ?? visible.find((conversation) => conversation.id === selectedId)
    : visible[0];
  const listError = workspaces.failed || conversations.failed;
  useEffect(() => {
    if (!showInbox || !selected || focusDetail.current !== selected.id) return;

    document.getElementById(`conversation-title-${selected.id}`)?.focus();
    focusDetail.current = "";
  }, [selected, showInbox]);

  function clearSelection() {
    focusDetail.current = "";
    setSelectedId("");
    setTimelineLink(undefined);
    setMobileDetail(false);
  }

  function resetFilters() {
    setTeamFilter("");
    setStatus("all");
    setScope("all");
    setUnreadOnly(false);
    setSearch("");
    setTagIds([]);
  }

  const openConversationFromLink = useCallback((id: string, noteId?: string | null) => {
    focusDetail.current = noteId ? "" : id;
    resetFilters();
    setSelectedId(id);
    setTimelineLink(noteId ? { id: noteId, kind: "internal_note" } : undefined);
    setMobileDetail(true);
    setRequestedView("inbox");
  }, []);

  useEffect(() => {
    const url = new URL(window.location.href);
    const id = url.searchParams.get("notification");
    const source = url.searchParams.get("workspace");
    if (id && source) setIncomingNotification({ id, workspaceId: source });
  }, []);

  const workspacesLoaded = Boolean(workspaces.value);
  const notificationWorkspaceAllowed = Boolean(workspaces.value?.some((item) => item.id === incomingNotification?.workspaceId));
  useEffect(() => {
    if (!workspacesLoaded || !incomingNotification) return;

    function finishLink() {
      const url = new URL(window.location.href);
      url.searchParams.delete("notification");
      url.searchParams.delete("workspace");
      window.history.replaceState(window.history.state, "", url);
      setIncomingNotification(undefined);
    }

    function unavailable() {
      setRequestedView("notifications");
      setNotificationNotice("이 알림을 열 수 없습니다.");
      finishLink();
    }

    const { id, workspaceId: targetWorkspace } = incomingNotification;
    if (!notificationWorkspaceAllowed) {
      unavailable();
      return;
    }
    const controller = new AbortController();
    const path = agentNotificationsPath(targetWorkspace) + "/" + encodeURIComponent(id);
    void (async () => {
      try {
        const { notification } = await api<{ notification: AgentNotification }>(path, { token, signal: controller.signal });
        if (!notification.read_at) await api(path, { token, signal: controller.signal, method: "PATCH" });
        if (controller.signal.aborted) return;
        setRequestedWorkspace(targetWorkspace);
        setNotificationNotice("");
        openConversationFromLink(notification.conversation_id, notification.timeline_entry_id);
        finishLink();
        refresh();
      } catch (error) {
        if (controller.signal.aborted) return;
        if (error instanceof ApiError && error.status === 401) expire();
        else unavailable();
      }
    })();
    return () => controller.abort();
  }, [incomingNotification, workspacesLoaded, notificationWorkspaceAllowed, token, expire, refresh, openConversationFromLink]);

  function changeWorkspace(id: string) {
    setRequestedWorkspace(id);
    clearSelection();
    resetFilters();
    setNotificationNotice("");
    setRequestedView("inbox");
  }

  const unconfirmed = notifications.unreadCount ?? 0;
  const title = showSettings ? "워크스페이스 설정" : showChannel ? "외부 채널" : showNotifications ? "알림함" : "상담함";

  return (
    <div className={`console ${mobileDetail && selected ? "show-detail" : ""}`}>
      <aside className="sidebar" aria-label="워크스페이스">
        <HelpdeskBrand />
        <div className="workspace">
          <label htmlFor="workspace-select">워크스페이스</label>
          <span className="select-wrap">
            <select id="workspace-select" data-testid="workspace-select" value={workspaceId}
              disabled={!workspaces.value?.length} onChange={(event) => changeWorkspace(event.target.value)}>
              {!workspaces.value?.length && <option value="">워크스페이스 없음</option>}
              {workspaces.value?.map((item) => <option key={item.id} value={item.id}>{item.name}</option>)}
            </select>
            <ChevronDown size={15} aria-hidden="true" />
          </span>
        </div>
        <nav aria-label="상담 도구" className="side-nav">
          <button className="side-link" type="button" aria-current={showInbox ? "page" : undefined}
            onClick={() => { setRequestedView("inbox"); clearSelection(); resetFilters(); }}>
            <InboxIcon size={18} aria-hidden="true" /> 상담함
          </button>
          <button className="side-link" type="button" aria-current={showNotifications ? "page" : undefined}
            data-testid="agent-notifications" onClick={() => setRequestedView("notifications")}>
            <Bell size={18} aria-hidden="true" /> 알림함
            {unconfirmed > 0 && (
              <span className="side-count" data-testid="agent-notification-count" role="img"
                aria-label={`미확인 알림 ${unconfirmed.toLocaleString("ko-KR")}건`}>
                {unconfirmed.toLocaleString("ko-KR")}
              </span>
            )}
          </button>
          {channelAccess.value && (
            <button className="side-link" type="button" aria-current={showChannel ? "page" : undefined}
              data-testid="external-channels" onClick={() => setRequestedView("channel")}>
              <Radio size={18} aria-hidden="true" /> 외부 채널
            </button>
          )}
          {canManageWorkspace && (
            <button className="side-link" type="button" aria-current={showSettings ? "page" : undefined}
              data-testid="workspace-settings" onClick={() => setRequestedView("settings")}>
              <Settings size={18} aria-hidden="true" /> 워크스페이스 설정
            </button>
          )}
        </nav>
        <div className="sidebar-footer">
          <span className="agent-avatar" aria-hidden="true">{email.slice(0, 1).toUpperCase()}</span>
          <span className="agent-email" title={email}>{email}</span>
          <button type="button" className="icon-button" disabled={signingOut}
            aria-label="로그아웃" title="로그아웃" onClick={signOut}>
            <LogOut size={18} />
          </button>
        </div>
      </aside>

      <main className="dashboard">
        <header className="topbar">
          <div>
            <h1>{title}</h1>
            {workspace && <span className="topbar-workspace">{workspace.name}</span>}
          </div>
          <div>
            {workspaceId && <StatusLabel connection={connection} />}
            {workspaceId && (
              <button className="icon-button mobile-channel-button mobile-notifications" type="button"
                data-testid="agent-notifications-mobile" aria-label={showNotifications ? "상담함" : "알림함"}
                aria-description={!showNotifications && unconfirmed > 0 ? `미확인 알림 ${unconfirmed.toLocaleString("ko-KR")}건` : undefined}
                onClick={() => setRequestedView(showNotifications ? "inbox" : "notifications")}>
                {showNotifications ? <InboxIcon size={18} aria-hidden="true" /> : <Bell size={18} aria-hidden="true" />}
                {!showNotifications && unconfirmed > 0 && (
                  <span className="mobile-alert-dot" aria-hidden="true" />
                )}
              </button>
            )}
            {channelAccess.value && (
              <button className="icon-button mobile-channel-button" type="button"
                onClick={() => setRequestedView(showChannel ? "inbox" : "channel")}
                aria-label={showChannel ? "상담함" : "외부 채널"}>
                {showChannel ? <InboxIcon size={18} /> : <Radio size={18} />}
              </button>
            )}
            {canManageWorkspace && (
              <button className="icon-button mobile-channel-button" type="button"
                data-testid="workspace-settings-mobile" onClick={() => setRequestedView(showSettings ? "inbox" : "settings")}
                aria-label={showSettings ? "상담함" : "워크스페이스 설정"}>
                {showSettings ? <InboxIcon size={18} aria-hidden="true" /> : <Settings size={18} aria-hidden="true" />}
              </button>
            )}
          </div>
        </header>

        {showSettings ? (
          <WorkspaceSettings key={workspaceId} workspaceId={workspaceId} token={token} expire={expire} revision={revision} />
        ) : showChannel ? (
          <ChannelPanel key={workspaceId} workspaceId={workspaceId} token={token} expire={expire} />
        ) : showNotifications ? (
          <NotificationsPanel key={workspaceId} workspaceId={workspaceId} token={token} expire={expire}
            notifications={notifications} push={push} refresh={refresh}
            openConversation={openConversationFromLink} notice={notificationNotice} />
        ) : <div className="inbox-grid">
          <section className="conversation-list" aria-label="상담 목록">
            <div className="list-heading">
              <h2>대화</h2>
              <button type="button" className="icon-button" onClick={refresh} title="새로고침" aria-label="상담함 새로고침">
                <RefreshCw size={16} />
              </button>
            </div>
            <div className="filters scope-filters" role="group" aria-label="상담 담당 필터">
              {SCOPES.map(({ key, label }) => (
                <button key={key} type="button" data-testid={`inbox-scope-${key}`} aria-pressed={scope === key}
                  onClick={() => { setScope(key); clearSelection(); }}>
                  {label}
                </button>
              ))}
            </div>
            <div className="inbox-list-controls">
              <label className="inbox-status-filter">
                <span className="sr-only">상담 상태</span>
                <select value={status} data-testid="inbox-status-filter"
                  onChange={(event) => { setStatus(event.target.value as Status); clearSelection(); }}>
                  {STATUSES.map(({ key, label }) => <option key={key} value={key}>{label}</option>)}
                </select>
                <ChevronDown size={14} aria-hidden="true" />
              </label>
              <button type="button" className="inbox-unread-filter" data-testid="inbox-unread-filter"
                aria-pressed={unreadOnly} onClick={() => { setUnreadOnly(!unreadOnly); clearSelection(); }}>
                안 읽음
                {conversations.unreadCount !== undefined && (
                  <span className="unread-conversation-count" data-testid="inbox-unread-count" aria-hidden="true">
                    {conversations.unreadCount.toLocaleString("ko-KR")}
                  </span>
                )}
              </button>
              <span className="sr-only" role="status" aria-atomic="true">
                {conversations.unreadCount === undefined ? "" :
                  `안 읽은 대화 ${conversations.unreadCount.toLocaleString("ko-KR")}건`}
              </span>
            </div>
            {Boolean(teamCatalog.value?.teams.length) && (
              <label className="inbox-team-filter">
                <span>팀 대기열</span>
                <select value={teamFilter} data-testid="inbox-team-filter" onChange={(event) => {
                  const teamId = event.target.value;
                  setTeamFilter(teamId);
                  setScope(teamId ? "unassigned" : "all");
                  setStatus(teamId ? "open" : "all");
                  clearSelection();
                }}>
                  <option value="">모든 팀</option>
                  <option value="none">팀 없음</option>
                  {teamCatalog.value?.teams.map((team) => <option key={team.id} value={team.id}>{team.name}{team.archived_at ? " (보관)" : ""}</option>)}
                </select>
              </label>
            )}
            <ConversationSearchFilters search={search} selectedIds={tagIds} tags={tags.value} failed={Boolean(tags.failed)}
              onSearch={(value) => { setSearch(value); clearSelection(); }}
              onSelect={(ids) => { setTagIds(ids.sort()); clearSelection(); }} onRefresh={refresh} />
            {listError && <p className="list-notice" role="alert">상담함을 불러오지 못했습니다. 새로고침을 눌러 주세요.</p>}
            {(workspaces.loading || conversations.loading) && <p className="list-notice" role="status">대화를 불러오는 중입니다.</p>}
            {!listError && !workspaces.loading && !conversations.loading && visible.length === 0 && (
              <p className="list-notice">{workspace ? search || tagIds.length ? "조건에 맞는 대화가 없습니다." :
                "해당 상태의 대화가 없습니다." : "등록된 워크스페이스가 없습니다."}</p>
            )}
            <div className="conversation-items">
              <ul>
                {visible.map((conversation) => {
                  const isSelected = selected?.id === conversation.id;
                  const unreadCount = conversation.unread_count ?? 0;
                  return (
                    <li key={conversation.id}>
                      <button type="button" className={`conversation-item ${isSelected ? "active" : ""}`}
                        data-testid={`conversation-${conversation.id}`} aria-current={isSelected ? "true" : undefined}
                        onClick={() => {
                          focusDetail.current = "";
                          setSelectedId(conversation.id);
                          const messageId = conversation.search_match?.message_id;
                          setTimelineLink(messageId ? { id: messageId, kind: "message" } : undefined);
                          setMobileDetail(true);
                        }}>
                        <span className="visitor-avatar"><MessageCircle size={17} aria-hidden="true" /></span>
                        <span className="conversation-item-copy">
                          <span className="conversation-item-title">{conversation.customer_name || visitorLabel(conversation.id)}</span>
                          <span className="conversation-preview">{conversation.search_match?.excerpt ?? conversation.last_message_preview ??
                            (conversation.status === "resolved" ? "종료된 대화" : "웹 채팅")}</span>
                          <TagBadges tags={conversation.tags} />
                        </span>
                        <span className="conversation-item-meta">
                          <span className="conversation-item-time">{formatActivity(activity(conversation))}</span>
                          {unreadCount > 0 && (
                            <span className="message-unread-badge" data-testid={`conversation-unread-${conversation.id}`} role="img"
                              aria-label={`안 읽은 메시지 ${unreadCount.toLocaleString("ko-KR")}개`}>
                              {unreadCount.toLocaleString("ko-KR")}
                            </span>
                          )}
                        </span>
                        <ChevronRight className="conversation-chevron" size={15} aria-hidden="true" />
                      </button>
                    </li>
                  );
                })}
              </ul>
              {conversations.failedMore && <p className="list-notice" role="alert">다음 대화를 불러오지 못했습니다.</p>}
              {conversations.canLoadMore && (
                <button className="secondary-button inbox-load-more" type="button" data-testid="inbox-load-more"
                  disabled={conversations.loadingMore} onClick={() => void conversations.loadMore()}>
                  {conversations.loadingMore ? "불러오는 중" : "대화 더 보기"}
                </button>
              )}
            </div>
          </section>

          {selected ? (
            <ConversationDetail key={`${workspaceId}/${selected.id}`} conversation={selected} token={token} workspaceId={workspaceId}
              members={members.value} teams={teamCatalog.value?.teams} revision={revision} refresh={refresh}
              explicitlyOpened={selectedId === selected.id} timelineLink={timelineLink} tagCatalog={tags.value}
              expire={expire} back={() => setMobileDetail(false)} openConversation={openConversationFromLink} />
          ) : (
            <section className="blank-detail" aria-label="대화 선택">
              <div className="blank-icon"><MessageCircle size={28} aria-hidden="true" /></div>
              <h2>{explicitSelection.failed ? "요청한 대화를 열 수 없습니다." : "대화를 선택하세요"}</h2>
            </section>
          )}
        </div>}
      </main>
    </div>
  );
}

function activity(conversation: Conversation) {
  return conversation.last_customer_message_at ?? conversation.created_at;
}
