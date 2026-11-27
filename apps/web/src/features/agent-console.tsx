"use client";

import { ArrowRight, LoaderCircle } from "lucide-react";
import { type FormEvent, useCallback, useEffect, useState } from "react";
import { api, ApiError, type Session } from "./api";
import { removeBrowserPushOnSignOut } from "./agent-browser-push";
import { type AgentSession, restoreAgentSession, storeAgentSession } from "./agent-session";
import { AuthLayout } from "./auth-layout";
import { Inbox } from "./inbox";
import { FirstSetup } from "./first-setup";

export function AgentConsole({ initialSession }: { initialSession?: AgentSession } = {}) {
  const [session, setSession] = useState<AgentSession | null | undefined>(initialSession);
  const [setupAvailable, setSetupAvailable] = useState<boolean | undefined>();
  const [startInSettings, setStartInSettings] = useState(false);
  const [signingOut, setSigningOut] = useState(false);
  const [notice, setNotice] = useState("");

  const expire = useCallback(() => {
    storeAgentSession(null);
    setSession(null);
    setStartInSettings(false);
    setNotice("세션이 종료되었습니다. 다시 로그인해 주세요.");
  }, []);

  const signOut = useCallback(async () => {
    if (!session || signingOut) return;

    setSigningOut(true);
    await removeBrowserPushOnSignOut(session.token, session.email, AbortSignal.timeout(2500)).catch(() => undefined);
    let revoked = true;
    try {
      await api("/agent/session", { token: session.token, method: "DELETE", signal: AbortSignal.timeout(2500) });
    } catch (error) {
      revoked = error instanceof ApiError && error.status === 401;
    }
    expire();
    setNotice(revoked ? "" : "이 브라우저에서 로그아웃했습니다. 서버 세션 종료는 확인하지 못했습니다.");
    setSigningOut(false);
  }, [expire, session, signingOut]);

  useEffect(() => {
    setSession(initialSession ?? restoreAgentSession());
  }, [initialSession]);

  useEffect(() => {
    if (session !== null || setupAvailable !== undefined) return;
    const controller = new AbortController();
    void api<{ available: boolean }>("/setup", { signal: controller.signal }).then(({ available }) => {
      if (!controller.signal.aborted) setSetupAvailable(available);
    }).catch(() => {
      if (!controller.signal.aborted) setSetupAvailable(false);
    });
    return () => controller.abort();
  }, [session, setupAvailable]);

  useEffect(() => {
    if (!session) return;
    const timer = window.setTimeout(expire, Math.max(0, Date.parse(session.expires_at) - Date.now()));
    return () => window.clearTimeout(timer);
  }, [session, expire]);

  function signedIn(next: AgentSession) {
    storeAgentSession(next);
    setNotice("");
    setSession(next);
  }

  if (session === undefined || (session === null && setupAvailable === undefined)) {
    return <main className="initial-loading" aria-label="상담함 불러오는 중"><LoaderCircle className="spinner" /></main>;
  }

  if (session) {
    return <Inbox token={session.token} email={session.email} initialWorkspaceId={session.workspaceId}
      startInSettings={startInSettings} expire={expire} signOut={signOut} signingOut={signingOut} />;
  }

  if (setupAvailable) {
    return <FirstSetup completed={(next) => {
      setSetupAvailable(false);
      setStartInSettings(true);
      signedIn(next);
    }} alreadyConfigured={() => {
      setSetupAvailable(false);
      setNotice("초기 설정이 완료된 설치입니다. 관리자 계정으로 로그인해 주세요.");
    }} />;
  }

  return <SignIn notice={notice} signedIn={signedIn} />;
}

function SignIn({ notice, signedIn }: { notice: string; signedIn: (session: AgentSession) => void }) {
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (busy) return;
    const data = new FormData(event.currentTarget);
    const email = String(data.get("email") ?? "").trim();
    const password = String(data.get("password") ?? "");

    setBusy(true);
    setError("");
    try {
      const result = await api<Session>("/agent/sessions", { method: "POST", body: { email, password } });
      signedIn({ ...result, email });
    } catch (error) {
      setError(error instanceof ApiError && (error.status === 401 || error.status === 422)
        ? "이메일 또는 비밀번호를 확인해 주세요."
        : "서버에 연결할 수 없습니다. 잠시 후 다시 시도해 주세요.");
    } finally {
      setBusy(false);
    }
  }

  return (
    <AuthLayout title="상담원 로그인" description="워크스페이스에 등록된 계정으로 로그인하세요.">
      <form onSubmit={submit}>
        <label htmlFor="agent-email">이메일</label>
        <input id="agent-email" name="email" type="email" autoComplete="username" maxLength={254}
          data-testid="agent-email" required />
        <label htmlFor="agent-password">비밀번호</label>
        <input id="agent-password" name="password" type="password" autoComplete="current-password"
          data-testid="agent-password" required />
        {(error || notice) && <p className="form-error" role="alert">{error || notice}</p>}
        <button className="primary-button" type="submit" data-testid="agent-signin" disabled={busy}>
          {busy ? "로그인 중" : "로그인"}
          {busy ? <LoaderCircle size={17} className="spinner" /> : <ArrowRight size={17} />}
        </button>
      </form>
    </AuthLayout>
  );
}
