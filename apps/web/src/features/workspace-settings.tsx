import { Copy, Inbox, Plus, RefreshCw, UserPlus } from "lucide-react";
import { type FormEvent, useCallback, useId, useState } from "react";
import { api, ApiError } from "./api";
import { useInboxResource } from "./use-inbox-resource";

type WebInbox = { id: string; name: string };
type Role = "admin" | "agent";
type Invitation = {
  id: string;
  email: string;
  role: Role;
  status: "pending" | "accepted" | "expired" | "revoked";
  expires_at: string;
};

const ROLE_LABELS: Record<Role, string> = { admin: "관리자", agent: "상담원" };
const INVITATION_STATUS = {
  pending: "대기 중",
  accepted: "수락됨",
  expired: "만료됨",
  revoked: "취소됨",
};
const shortDate = new Intl.DateTimeFormat("ko-KR", { dateStyle: "medium", timeStyle: "short" });

function CopyField({ label, value, inputTestId, buttonTestId, multiline = false }: {
  label: string;
  value: string;
  inputTestId: string;
  buttonTestId: string;
  multiline?: boolean;
}) {
  const id = useId();
  const [notice, setNotice] = useState("");

  async function copy() {
    try {
      await navigator.clipboard.writeText(value);
      setNotice("복사했습니다.");
    } catch {
      const field = document.getElementById(id);
      if (field instanceof HTMLInputElement || field instanceof HTMLTextAreaElement) {
        field.focus();
        field.select();
      }
      setNotice("선택된 내용을 직접 복사해 주세요.");
    }
  }

  return (
    <div className="settings-copy">
      <label htmlFor={id}>{label}</label>
      <div className="settings-copy-value">
        {multiline
          ? <textarea id={id} data-testid={inputTestId} value={value} readOnly rows={3} spellCheck={false} />
          : <input id={id} data-testid={inputTestId} value={value} readOnly spellCheck={false} />}
        <button type="button" className="secondary-button" onClick={() => void copy()}
          aria-label={`${label} 복사`} data-testid={buttonTestId}>
          <Copy size={15} aria-hidden="true" /> 복사
        </button>
      </div>
      {notice && <p className="field-hint" role="status">{notice}</p>}
    </div>
  );
}

export function WorkspaceSettings({ workspaceId, token, expire }: {
  workspaceId: string;
  token: string;
  expire: () => void;
}) {
  const base = `/workspaces/${encodeURIComponent(workspaceId)}`;
  const [inboxRevision, setInboxRevision] = useState(0);
  const [inviteRevision, setInviteRevision] = useState(0);
  const [inboxBusy, setInboxBusy] = useState(false);
  const [inviteBusy, setInviteBusy] = useState(false);
  const [revoking, setRevoking] = useState<string | null>(null);
  const [inboxError, setInboxError] = useState("");
  const [inviteError, setInviteError] = useState("");
  const [issued, setIssued] = useState<{ invitationId: string; link: string } | null>(null);

  const loadInboxes = useCallback(async (signal: AbortSignal) => {
    return (await api<{ inboxes: WebInbox[] }>(base + "/inboxes", { token, signal })).inboxes;
  }, [base, token]);
  const loadInvitations = useCallback(async (signal: AbortSignal) => {
    return (await api<{ invitations: Invitation[] }>(base + "/invitations", { token, signal })).invitations;
  }, [base, token]);
  const inboxes = useInboxResource(workspaceId, inboxRevision, loadInboxes, expire);
  const invitations = useInboxResource(workspaceId, inviteRevision, loadInvitations, expire);
  const issuedStatus = issued && invitations.value?.find((invitation) => invitation.id === issued.invitationId)?.status;
  const showIssued = issued && (!issuedStatus || issuedStatus === "pending");

  function report(failure: unknown, fallback: string, setError: (message: string) => void) {
    if (failure instanceof ApiError && failure.status === 401) {
      expire();
    } else {
      setError(fallback);
    }
  }

  async function createInbox(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (inboxBusy) return;
    const form = event.currentTarget;
    const name = String(new FormData(form).get("name") ?? "").trim();
    if (!name) {
      setInboxError("상담함 이름을 입력해 주세요.");
      return;
    }
    setInboxBusy(true);
    setInboxError("");
    try {
      await api<{ inbox: WebInbox }>(base + "/inboxes", { token, method: "POST", body: { name } });
      form.reset();
      setInboxRevision((value) => value + 1);
    } catch (failure) {
      report(failure, "상담함을 만들지 못했습니다. 이름을 확인하고 다시 시도해 주세요.", setInboxError);
    } finally {
      setInboxBusy(false);
    }
  }

  async function issueInvitation(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (inviteBusy) return;
    const form = event.currentTarget;
    const fields = new FormData(form);
    setInviteBusy(true);
    setInviteError("");
    try {
      const result = await api<{ invitation: Invitation; invitation_token: string }>(base + "/invitations", {
        token,
        method: "POST",
        body: { email: String(fields.get("email") ?? "").trim(), role: fields.get("role") },
      });
      const link = new URL("/invite", window.location.origin);
      link.hash = encodeURIComponent(result.invitation_token);
      setIssued({ invitationId: result.invitation.id, link: link.href });
      setInviteRevision((value) => value + 1);
      form.reset();
    } catch (failure) {
      report(failure, failure instanceof ApiError && failure.status === 409
        ? "이미 등록된 팀원이거나 대기 중인 초대가 있는 이메일입니다."
        : "초대 링크를 발급하지 못했습니다. 다시 시도해 주세요.", setInviteError);
    } finally {
      setInviteBusy(false);
    }
  }

  async function revoke(invitation: Invitation) {
    if (revoking) return;
    setRevoking(invitation.id);
    setInviteError("");
    try {
      await api<void>(`${base}/invitations/${encodeURIComponent(invitation.id)}`, {
        token, method: "DELETE",
      });
      setIssued((current) => current?.invitationId === invitation.id ? null : current);
      setInviteRevision((value) => value + 1);
    } catch (failure) {
      report(failure, "초대를 취소하지 못했습니다. 다시 시도해 주세요.", setInviteError);
    } finally {
      setRevoking(null);
    }
  }

  return (
    <div className="channel-panel workspace-settings">
      <section className="channel-card" aria-labelledby="web-inboxes-heading">
        <h2 id="web-inboxes-heading">웹 상담함</h2>
        <form onSubmit={createInbox}>
          <label htmlFor="inbox-name">상담함 이름</label>
          <input id="inbox-name" data-testid="inbox-name" name="name" maxLength={120} required />
          {inboxError && <p className="form-error" role="alert">{inboxError}</p>}
          <button type="submit" className="primary-button" data-testid="create-inbox" disabled={inboxBusy}>
            <Plus size={16} aria-hidden="true" />{inboxBusy ? "생성 중" : "상담함 만들기"}
          </button>
        </form>
        {inboxes.loading && <p className="field-hint settings-notice" role="status">상담함을 불러오는 중입니다.</p>}
        {inboxes.failed && <p className="form-error" role="alert">상담함 목록을 불러오지 못했습니다.</p>}
        <ul className="settings-list" aria-label="웹 상담함 설치 코드">
          {inboxes.value?.map(({ id, name }) => {
            const snippet = `<script defer src="${window.location.origin}/widget/embed.js"\n  data-inbox-id="${id}"></script>`;
            return (
              <li key={id}>
                <h3><Inbox size={15} aria-hidden="true" />{name}</h3>
                <CopyField label="위젯 설치 코드" value={snippet} multiline
                  inputTestId={`widget-snippet-${id}`} buttonTestId={`copy-widget-${id}`} />
              </li>
            );
          })}
        </ul>
      </section>
      <section className="channel-card" aria-labelledby="invitations-heading">
        <div className="settings-heading">
          <h2 id="invitations-heading">팀원 초대</h2>
          <button className="icon-button" type="button" aria-label="초대 목록 새로고침"
            onClick={() => setInviteRevision((value) => value + 1)}><RefreshCw size={16} aria-hidden="true" /></button>
        </div>
        <form onSubmit={issueInvitation}>
          <label htmlFor="invite-email">초대할 이메일</label>
          <input id="invite-email" data-testid="invite-email" name="email" type="email" maxLength={254} required />
          <label htmlFor="invite-role">역할</label>
          <select id="invite-role" data-testid="invite-role" name="role" defaultValue="agent">
            <option value="agent">상담원</option>
            <option value="admin">관리자</option>
          </select>
          {inviteError && <p className="form-error" role="alert">{inviteError}</p>}
          <button type="submit" className="primary-button" data-testid="issue-invitation" disabled={inviteBusy}>
            <UserPlus size={16} aria-hidden="true" />{inviteBusy ? "발급 중" : "초대 링크 만들기"}
          </button>
        </form>
        {showIssued && (
          <div className="issued-invitation" aria-live="polite">
            <CopyField key={issued.invitationId} label="초대 링크" value={issued.link}
              inputTestId="invitation-link" buttonTestId="copy-invitation" />
            <p className="field-hint">복사한 링크를 팀원에게 전달하세요. 링크는 7일 동안 유효합니다.</p>
          </div>
        )}
        {invitations.loading && <p className="field-hint settings-notice" role="status">초대 목록을 불러오는 중입니다.</p>}
        {invitations.failed && <p className="form-error" role="alert">초대 목록을 불러오지 못했습니다.</p>}
        <ul className="settings-list invitation-list" aria-label="팀원 초대 목록">
          {invitations.value?.map((invitation) => (
            <li key={invitation.id}>
              <div>
                <strong>{invitation.email}</strong>
                <p className="field-hint">{ROLE_LABELS[invitation.role]} · {INVITATION_STATUS[invitation.status]}</p>
                {invitation.status === "pending" && (
                  <time className="field-hint" dateTime={invitation.expires_at}>만료 {shortDate.format(new Date(invitation.expires_at))}</time>
                )}
              </div>
              {invitation.status === "pending" && (
                <button type="button" className="secondary-button" onClick={() => void revoke(invitation)}
                  disabled={revoking !== null} data-testid={`revoke-invitation-${invitation.id}`}>
                  {revoking === invitation.id ? "취소 중" : "초대 취소"}
                </button>
              )}
            </li>
          ))}
        </ul>
      </section>
    </div>
  );
}
