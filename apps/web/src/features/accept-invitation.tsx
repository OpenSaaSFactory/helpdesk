"use client";

import { ArrowRight, LoaderCircle } from "lucide-react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { type FormEvent, useEffect, useRef, useState } from "react";
import { api, ApiError, type Session } from "./api";
import { AgentConsole } from "./agent-console";
import { type AgentSession, restoreAgentSession, storeAgentSession, validNewPassword } from "./agent-session";
import { AuthLayout } from "./auth-layout";

type InvitationPreview = {
  workspace_name: string;
  email: string;
  role: "admin" | "agent";
  requires_sign_in: boolean;
};
const invalidInvitation = "유효한 초대 링크를 확인할 수 없습니다. 관리자에게 새 링크를 요청해 주세요.";

export function AcceptInvitation() {
  const router = useRouter();
  const [invitationToken, setInvitationToken] = useState<string>();
  const [preview, setPreview] = useState<InvitationPreview>();
  const [knownSession, setKnownSession] = useState<AgentSession | null>(null);
  const [joined, setJoined] = useState<AgentSession>();
  const [pageError, setPageError] = useState("");
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  const pendingAcceptance = useRef<AbortController | null>(null);

  useEffect(() => {
    function readLink() {
      pendingAcceptance.current?.abort();
      pendingAcceptance.current = null;
      setInvitationToken(window.location.hash.slice(1));
      setKnownSession(restoreAgentSession());
      setPreview(undefined);
      setPageError("");
      setError("");
      setBusy(false);
    }

    readLink();
    window.addEventListener("hashchange", readLink);
    return () => {
      window.removeEventListener("hashchange", readLink);
      pendingAcceptance.current?.abort();
    };
  }, []);

  useEffect(() => {
    if (invitationToken === undefined) return;
    if (!/^[A-Za-z0-9_-]{32,256}$/.test(invitationToken)) {
      setPageError(invalidInvitation);
      return;
    }

    const controller = new AbortController();
    void api<InvitationPreview>("/invitations/preview", {
      method: "POST", body: { invitation_token: invitationToken }, signal: controller.signal,
    }).then((result) => {
      if (!controller.signal.aborted && window.location.hash.slice(1) === invitationToken) setPreview(result);
    }).catch((failure: unknown) => {
      if (controller.signal.aborted || window.location.hash.slice(1) !== invitationToken) return;
      setPageError(failure instanceof ApiError && failure.status === 404
        ? invalidInvitation
        : "초대를 불러오지 못했습니다. 페이지를 새로고침해 주세요.");
    });
    return () => controller.abort();
  }, [invitationToken]);

  const matchingSession = preview?.requires_sign_in && knownSession &&
    knownSession.email.trim().toLowerCase() === preview.email.trim().toLowerCase() ? knownSession : null;

  async function accept(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!preview || !invitationToken || busy || pendingAcceptance.current ||
        window.location.hash.slice(1) !== invitationToken) return;
    const password = String(new FormData(event.currentTarget).get("password") ?? "");
    if (!preview.requires_sign_in && !validNewPassword(password)) {
      setError("비밀번호는 12자 이상, UTF-8 기준 72바이트 이하여야 합니다.");
      return;
    }

    const controller = new AbortController();
    pendingAcceptance.current = controller;
    const linkIsCurrent = () => !controller.signal.aborted && window.location.hash.slice(1) === invitationToken;
    let redirecting = false;
    setBusy(true);
    setError("");
    try {
      let agentToken = matchingSession?.token;
      if (preview.requires_sign_in && !agentToken) {
        const session = await api<Session>("/agent/sessions", {
          method: "POST", body: { email: preview.email, password }, signal: controller.signal,
        });
        if (!linkIsCurrent()) return;
        agentToken = session.token;
      }

      const accepted = await api<Session & { workspace_id: string }>("/invitations/accept", {
        token: agentToken, method: "POST", signal: controller.signal,
        body: { invitation_token: invitationToken, ...(preview.requires_sign_in ? {} : { password }) },
      });
      if (!linkIsCurrent()) return;
      const session = {
        token: accepted.token,
        expires_at: accepted.expires_at,
        email: preview.email,
        workspaceId: accepted.workspace_id,
      };
      redirecting = true;
      if (storeAgentSession(session)) {
        router.replace("/");
      } else {
        window.history.replaceState(null, "", "/");
        setJoined(session);
      }
    } catch (failure) {
      if (!linkIsCurrent()) return;
      if (failure instanceof ApiError && failure.status === 404) {
        setPageError(invalidInvitation);
      } else if (failure instanceof ApiError && (failure.status === 401 || failure.status === 403)) {
        setKnownSession(null);
        setPreview({ ...preview, requires_sign_in: true });
        setError(preview.requires_sign_in
          ? "초대받은 이메일의 계정으로 로그인해 주세요."
          : "이 이메일로 등록된 계정으로 로그인해 계속해 주세요.");
      } else {
        setError("초대를 수락하지 못했습니다. 입력 내용을 확인하고 다시 시도해 주세요.");
      }
    } finally {
      if (pendingAcceptance.current === controller) {
        pendingAcceptance.current = null;
        if (!redirecting && linkIsCurrent()) setBusy(false);
      }
    }
  }

  if (joined) return <AgentConsole initialSession={joined} />;
  if (pageError) {
    return (
      <AuthLayout title="팀원 초대">
        <p className="form-error" role="alert">{pageError}</p>
        <Link className="secondary-button auth-back-link" href="/">로그인으로 돌아가기</Link>
      </AuthLayout>
    );
  }
  if (!preview) {
    return <main className="initial-loading" aria-label="초대 불러오는 중"><LoaderCircle className="spinner" /></main>;
  }

  return (
    <AuthLayout title="팀원 초대" description={`${preview.workspace_name}에 초대되었습니다.`}>
      <form key={invitationToken} onSubmit={accept}>
        <label htmlFor="invited-email">이메일</label>
        <input id="invited-email" value={preview.email} type="email" autoComplete="username" readOnly />
        <p className="field-hint">역할 {preview.role === "admin" ? "관리자" : "상담원"}</p>
        {!matchingSession && (
          <>
            <label htmlFor="invite-password">{preview.requires_sign_in ? "기존 계정 비밀번호" : "새 비밀번호"}</label>
            <input id="invite-password" name="password" data-testid="invite-password" type="password"
              autoComplete={preview.requires_sign_in ? "current-password" : "new-password"}
              minLength={preview.requires_sign_in ? undefined : 12}
              aria-describedby={preview.requires_sign_in ? undefined : "invite-password-hint"} required />
            {!preview.requires_sign_in && <p className="field-hint" id="invite-password-hint">12자 이상으로 입력하세요.</p>}
          </>
        )}
        {error && <p className="form-error" role="alert">{error}</p>}
        <button className="primary-button" type="submit" data-testid="accept-invitation" disabled={busy}>
          {busy ? "수락 중" : "초대 수락"}
          {busy ? <LoaderCircle size={17} className="spinner" /> : <ArrowRight size={17} />}
        </button>
      </form>
    </AuthLayout>
  );
}
