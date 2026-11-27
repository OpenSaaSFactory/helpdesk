import { Copy, Inbox, KeyRound, Plus, RefreshCw, UserPlus } from "lucide-react";
import { type FormEvent, useCallback, useId, useState } from "react";
import { api, ApiError } from "./api";
import { CustomerReplySettings, type CustomerReplySettingsValue } from "./customer-reply-settings";
import { ConversationTagSettings } from "./conversation-tags";
import { SavedReplySettings } from "./saved-reply-settings";
import { TeamRoutingSettings } from "./team-routing-settings";
import type { RoutingInbox } from "./team-routing";
import { useInboxResource } from "./use-inbox-resource";

type WebInbox = RoutingInbox & { identity_source_id?: string | null; customer_reply_notifications?: CustomerReplySettingsValue };
type IdentitySource = { id: string; name: string };
type IssuedIdentityKey = { identity_source: IdentitySource; signing_key: string };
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

export function WorkspaceSettings({ workspaceId, token, expire, revision = 0 }: {
  workspaceId: string;
  token: string;
  expire: () => void;
  revision?: number;
}) {
  const base = `/workspaces/${encodeURIComponent(workspaceId)}`;
  const [inboxRevision, setInboxRevision] = useState(0);
  const [inviteRevision, setInviteRevision] = useState(0);
  const [identityRevision, setIdentityRevision] = useState(0);
  const [inboxBusy, setInboxBusy] = useState(false);
  const [inviteBusy, setInviteBusy] = useState(false);
  const [keyOperation, setKeyOperation] = useState("");
  const [binding, setBinding] = useState<{ inboxId: string; sourceId: string }>();
  const [revoking, setRevoking] = useState<string | null>(null);
  const [inboxError, setInboxError] = useState("");
  const [inviteError, setInviteError] = useState("");
  const [identityError, setIdentityError] = useState("");
  const [issued, setIssued] = useState<{ invitationId: string; link: string } | null>(null);
  const [issuedKey, setIssuedKey] = useState<IssuedIdentityKey>();

  const loadInboxes = useCallback(async (signal: AbortSignal) => {
    return (await api<{ inboxes: WebInbox[] }>(base + "/inboxes", { token, signal })).inboxes;
  }, [base, token]);
  const loadInvitations = useCallback(async (signal: AbortSignal) => {
    return (await api<{ invitations: Invitation[] }>(base + "/invitations", { token, signal })).invitations;
  }, [base, token]);
  const loadIdentitySources = useCallback(async (signal: AbortSignal) => {
    return (await api<{ identity_sources: IdentitySource[] }>(base + "/identity_sources", { token, signal })).identity_sources;
  }, [base, token]);
  const inboxes = useInboxResource(workspaceId, inboxRevision, loadInboxes, expire);
  const invitations = useInboxResource(workspaceId, inviteRevision, loadInvitations, expire);
  const identitySources = useInboxResource(workspaceId, identityRevision, loadIdentitySources, expire);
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

  async function createIdentitySource(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (keyOperation) return;
    const form = event.currentTarget;
    const name = String(new FormData(form).get("name") ?? "").trim();
    if (!name) {
      setIdentityError("식별 출처 이름을 입력해 주세요.");
      return;
    }
    setKeyOperation("create");
    setIdentityError("");
    try {
      const result = await api<IssuedIdentityKey>(base + "/identity_sources", { token, method: "POST", body: { name } });
      setIssuedKey(result);
      setIdentityRevision((value) => value + 1);
      form.reset();
    } catch (failure) {
      report(failure, "식별 출처를 만들지 못했습니다. 다시 시도해 주세요.", setIdentityError);
    } finally {
      setKeyOperation("");
    }
  }

  async function rotateIdentityKey(source: IdentitySource) {
    if (keyOperation || !window.confirm("서명 키를 교체하면 고객 사이트에 새 키를 적용해야 합니다. 키를 교체할까요?")) return;

    setKeyOperation(source.id);
    setIdentityError("");
    if (issuedKey?.identity_source.id === source.id) setIssuedKey(undefined);
    try {
      const result = await api<IssuedIdentityKey>(base + `/identity_sources/${encodeURIComponent(source.id)}/rotate`, {
        token, method: "POST",
      });
      setIssuedKey(result);
      setIdentityRevision((value) => value + 1);
    } catch (failure) {
      report(failure, "서명 키를 교체하지 못했습니다. 다시 시도해 주세요.", setIdentityError);
    } finally {
      setKeyOperation("");
    }
  }

  async function bindIdentitySource(inboxId: string, sourceId: string) {
    if (binding) return;
    setBinding({ inboxId, sourceId });
    setInboxError("");
    try {
      await api<{ inbox: WebInbox }>(base + `/inboxes/${encodeURIComponent(inboxId)}/identity_source`, {
        token, method: "PATCH", body: { identity_source_id: sourceId || null },
      });
      setInboxRevision((value) => value + 1);
    } catch (failure) {
      report(failure, "상담함의 식별 출처를 변경하지 못했습니다.", setInboxError);
    } finally {
      setBinding(undefined);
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
          {inboxes.value?.map(({ id, name, identity_source_id, customer_reply_notifications }) => {
            const snippet = `<script defer src="${window.location.origin}/widget/embed.js"\n  data-inbox-id="${id}"></script>`;
            return (
              <li key={id}>
                <h3><Inbox size={15} aria-hidden="true" />{name}</h3>
                <CopyField label="위젯 설치 코드" value={snippet} multiline
                  inputTestId={`widget-snippet-${id}`} buttonTestId={`copy-widget-${id}`} />
                <div className="inbox-identity">
                  <label htmlFor={`inbox-identity-source-${id}`}>회원 식별 출처</label>
                  <select id={`inbox-identity-source-${id}`} data-testid={`inbox-identity-source-${id}`}
                    value={(binding?.inboxId === id ? binding.sourceId : identity_source_id) ?? ""}
                    disabled={Boolean(binding) || identitySources.loading || identitySources.failed}
                    onChange={(event) => void bindIdentitySource(id, event.target.value)}>
                    <option value="">연결 안 함</option>
                    {identitySources.value?.map((source) => <option key={source.id} value={source.id}>{source.name}</option>)}
                  </select>
                </div>
                {customer_reply_notifications && (
                  <CustomerReplySettings inboxId={id} base={base} token={token} settings={customer_reply_notifications}
                    memberInbox={Boolean(identity_source_id)} expire={expire} reload={() => setInboxRevision(value => value + 1)} />
                )}
              </li>
            );
          })}
        </ul>
      </section>
      <TeamRoutingSettings workspaceId={workspaceId} token={token} expire={expire} revision={revision}
        inboxes={inboxes.value ?? []} reloadInboxes={() => setInboxRevision((value) => value + 1)} />
      <ConversationTagSettings workspaceId={workspaceId} token={token} expire={expire} />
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
      <section className="channel-card" aria-labelledby="identity-sources-heading">
        <h2 id="identity-sources-heading">회원 식별 출처</h2>
        <p className="field-hint identity-intro">같은 회원 체계를 쓰는 웹 상담함에는 같은 식별 출처를 연결하세요.</p>
        <p className="field-hint identity-intro">셀프 호스팅 환경에서는 서버의 <code>SECRET_KEY_BASE</code>를 고정한 뒤 설정하세요.</p>
        <form onSubmit={createIdentitySource}>
          <label htmlFor="identity-source-name">식별 출처 이름</label>
          <input id="identity-source-name" name="name" data-testid="identity-source-name" maxLength={120} required />
          <button type="submit" className="primary-button" data-testid="identity-source-create" disabled={Boolean(keyOperation)}>
            <Plus size={16} aria-hidden="true" />{keyOperation === "create" ? "생성 중" : "식별 출처 만들기"}
          </button>
        </form>
        {identityError && <p className="form-error settings-notice" role="alert">{identityError}</p>}
        {issuedKey && (
          <div className="issued-invitation" aria-live="polite">
            <CopyField key={identityRevision} label={`${issuedKey.identity_source.name} 서명 키`} value={issuedKey.signing_key}
              inputTestId="identity-signing-key" buttonTestId="identity-signing-key-copy" />
            <p className="field-hint">서명 키는 발급 직후에만 표시됩니다. 복사하여 고객 사이트 서버에 보관하세요.</p>
            <button type="button" className="secondary-button identity-dismiss" onClick={() => setIssuedKey(undefined)}>
              서명 키 닫기
            </button>
          </div>
        )}
        {identitySources.loading && <p className="field-hint settings-notice" role="status">식별 출처를 불러오는 중입니다.</p>}
        {identitySources.failed && <p className="form-error" role="alert">식별 출처를 불러오지 못했습니다.</p>}
        <ul className="settings-list invitation-list" aria-label="회원 식별 출처 목록">
          {identitySources.value?.map((source) => (
            <li key={source.id}>
              <div>
                <strong>{source.name}</strong>
                <p className="field-hint">출처 ID {source.id}</p>
              </div>
              <button type="button" className="secondary-button" disabled={Boolean(keyOperation)}
                data-testid={`identity-rotate-${source.id}`} onClick={() => void rotateIdentityKey(source)}>
                <KeyRound size={15} aria-hidden="true" />{keyOperation === source.id ? "교체 중" : "키 교체"}
              </button>
            </li>
          ))}
        </ul>
      </section>
      <SavedReplySettings workspaceId={workspaceId} token={token} expire={expire} />
    </div>
  );
}
