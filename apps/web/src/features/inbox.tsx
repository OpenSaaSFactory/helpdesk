import { ChevronDown, ChevronRight, Inbox as InboxIcon, LogOut, MessageCircle, Radio, RefreshCw, Settings } from "lucide-react";
import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { api, ApiError, collection, type Conversation, conversationPath, type Member, type Workspace } from "./api";
import { HelpdeskBrand } from "./brand";
import { ChannelPanel, channelPath } from "./channel-panel";
import { ConversationDetail, visitorLabel } from "./conversation-detail";
import { useInboxResource } from "./use-inbox-resource";
import { type ConnectionState, useInboxStream } from "./use-inbox-stream";
import { WorkspaceSettings } from "./workspace-settings";

type Filter = "all" | "open" | "resolved";
type View = "inbox" | "channel" | "settings";
const FILTERS: { key: Filter; label: string }[] = [
  { key: "all", label: "전체" },
  { key: "open", label: "진행 중" },
  { key: "resolved", label: "종료" },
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

export function Inbox({ token, email, initialWorkspaceId, startInSettings, expire, signOut }: {
  token: string;
  email: string;
  initialWorkspaceId?: string;
  startInSettings: boolean;
  expire: () => void;
  signOut: () => void;
}) {
  const [requestedWorkspace, setRequestedWorkspace] = useState(initialWorkspaceId ?? "");
  const [selectedId, setSelectedId] = useState("");
  const [filter, setFilter] = useState<Filter>("all");
  const [mobileDetail, setMobileDetail] = useState(false);
  const [requestedView, setRequestedView] = useState<View>(startInSettings ? "settings" : "inbox");
  const [revision, setRevision] = useState(0);
  const focusHistorySelection = useRef("");
  const refresh = useCallback(() => setRevision((value) => value + 1), []);

  const loadWorkspaces = useCallback(async (signal: AbortSignal) => {
    return (await api<{ workspaces: Workspace[] }>("/agent/workspaces", { token, signal })).workspaces;
  }, [token]);
  const workspaces = useInboxResource(token, revision, loadWorkspaces, expire);
  const workspace = workspaces.value?.find((item) => item.id === requestedWorkspace) ?? workspaces.value?.[0];
  const workspaceId = workspace?.id ?? "";
  const connection = useInboxStream(token, workspaceId, refresh);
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
  const showInbox = !showSettings && !showChannel;

  const loadConversations = useCallback((signal: AbortSignal) => {
    return collection<"conversations", Conversation>(conversationPath(workspaceId), "conversations", token, signal);
  }, [workspaceId, token]);
  const conversations = useInboxResource(workspaceId, revision, loadConversations, expire);

  const loadMembers = useCallback(async (signal: AbortSignal) => {
    const members = await api<{ members: Member[] }>(
      `/workspaces/${encodeURIComponent(workspaceId)}/members`,
      { token, signal },
    );
    return members.members;
  }, [workspaceId, token]);
  const members = useInboxResource(workspaceId, revision, loadMembers, expire);

  const sorted = useMemo(
    () => [...(conversations.value ?? [])].sort((first, second) =>
      activity(second).localeCompare(activity(first))),
    [conversations.value],
  );
  const visible = sorted.filter((item) => filter === "all" || item.status === filter);
  const selected = selectedId ? sorted.find((conversation) => conversation.id === selectedId) : visible[0];
  const listError = workspaces.failed || conversations.failed;
  useEffect(() => {
    if (!selected || focusHistorySelection.current !== selected.id) return;

    document.getElementById(`conversation-title-${selected.id}`)?.focus();
    focusHistorySelection.current = "";
  }, [selected]);

  function changeWorkspace(id: string) {
    setRequestedWorkspace(id);
    focusHistorySelection.current = "";
    setSelectedId("");
    setFilter("all");
    setMobileDetail(false);
    setRequestedView("inbox");
  }

  function changeFilter(value: Filter) {
    setFilter(value);
    focusHistorySelection.current = "";
    setSelectedId("");
    setMobileDetail(false);
  }

  function openContactConversation(id: string) {
    focusHistorySelection.current = id;
    setFilter("all");
    setSelectedId(id);
    setMobileDetail(true);
    if (!sorted.some((conversation) => conversation.id === id)) refresh();
  }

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
            onClick={() => { setRequestedView("inbox"); changeFilter("all"); }}>
            <InboxIcon size={18} aria-hidden="true" /> 상담함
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
          <button type="button" className="icon-button" aria-label="로그아웃" title="로그아웃" onClick={signOut}>
            <LogOut size={18} />
          </button>
        </div>
      </aside>

      <main className="dashboard">
        <header className="topbar">
          <div>
            <h1>{showSettings ? "워크스페이스 설정" : showChannel ? "외부 채널" : "상담함"}</h1>
            {workspace && <span className="topbar-workspace">{workspace.name}</span>}
          </div>
          <div>
            {workspaceId && <StatusLabel connection={connection} />}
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
          <WorkspaceSettings key={workspaceId} workspaceId={workspaceId} token={token} expire={expire} />
        ) : showChannel ? (
          <ChannelPanel key={workspaceId} workspaceId={workspaceId} token={token} expire={expire} />
        ) : <div className="inbox-grid">
          <section className="conversation-list" aria-label="상담 목록">
            <div className="list-heading">
              <h2>대화</h2>
              <button type="button" className="icon-button" onClick={refresh} title="새로고침" aria-label="상담함 새로고침">
                <RefreshCw size={16} />
              </button>
            </div>
            <div className="filters" aria-label="상담 상태 필터">
              {FILTERS.map(({ key, label }) => (
                <button key={key} type="button" onClick={() => changeFilter(key)} aria-pressed={filter === key}>
                  {label}
                </button>
              ))}
            </div>
            {listError && <p className="list-notice" role="alert">상담함을 불러오지 못했습니다. 새로고침을 눌러 주세요.</p>}
            {(workspaces.loading || conversations.loading) && <p className="list-notice" role="status">대화를 불러오는 중입니다.</p>}
            {!listError && !workspaces.loading && !conversations.loading && visible.length === 0 && (
              <p className="list-notice">{workspace ? "해당 상태의 대화가 없습니다." : "등록된 워크스페이스가 없습니다."}</p>
            )}
            <ul className="conversation-items">
              {visible.map((conversation) => {
                const isSelected = selected?.id === conversation.id;
                return (
                  <li key={conversation.id}>
                    <button type="button" className={`conversation-item ${isSelected ? "active" : ""}`}
                      data-testid={`conversation-${conversation.id}`} aria-current={isSelected ? "true" : undefined}
                      onClick={() => {
                        focusHistorySelection.current = "";
                        setSelectedId(conversation.id);
                        setMobileDetail(true);
                      }}>
                      <span className="visitor-avatar"><MessageCircle size={17} aria-hidden="true" /></span>
                      <span className="conversation-item-copy">
                        <span className="conversation-item-title">{conversation.customer_name || visitorLabel(conversation.id)}</span>
                        <span className="conversation-preview">{conversation.last_message_preview ??
                          (conversation.status === "resolved" ? "종료된 대화" : "웹 채팅")}</span>
                      </span>
                      <span className="conversation-item-time">{formatActivity(activity(conversation))}</span>
                      <ChevronRight className="conversation-chevron" size={15} aria-hidden="true" />
                    </button>
                  </li>
                );
              })}
            </ul>
          </section>

          {selected ? (
            <ConversationDetail key={selected.id} conversation={selected} token={token} workspaceId={workspaceId}
              members={members.value} revision={revision} refresh={refresh}
              expire={expire} back={() => setMobileDetail(false)} openConversation={openContactConversation} />
          ) : (
            <section className="blank-detail" aria-label="대화 선택">
              <div className="blank-icon"><MessageCircle size={28} aria-hidden="true" /></div>
              <h2>대화를 선택하세요</h2>
            </section>
          )}
        </div>}
      </main>
    </div>
  );
}

function activity(conversation: Conversation) {
  return conversation.last_message_at ?? conversation.updated_at ?? conversation.created_at;
}
