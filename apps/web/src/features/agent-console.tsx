"use client";

import { ArrowRight, Headphones, LoaderCircle } from "lucide-react";
import { type FormEvent, useCallback, useEffect, useState } from "react";
import { api, ApiError, type Session } from "./api";
import { HelpdeskBrand } from "./brand";
import { Inbox } from "./inbox";

type AgentSession = Session & { email: string };
const SESSION_KEY = "helpdesk.agent-session";

function restoreSession(): AgentSession | null {
  try {
    const session = JSON.parse(sessionStorage.getItem(SESSION_KEY) ?? "null") as AgentSession | null;
    if (session && typeof session.token === "string" && typeof session.email === "string" &&
        Date.parse(session.expires_at) > Date.now()) return session;
  } catch {
    // Storage may be disabled or contain a past format.
  }
  return null;
}

export function AgentConsole() {
  const [session, setSession] = useState<AgentSession | null | undefined>();
  const [notice, setNotice] = useState("");

  const expire = useCallback(() => {
    try {
      sessionStorage.removeItem(SESSION_KEY);
    } catch {
      // In-memory sessions can still be cleared.
    }
    setSession(null);
    setNotice("세션이 종료되었습니다. 다시 로그인해 주세요.");
  }, []);

  const signOut = useCallback(() => {
    expire();
    setNotice("");
  }, [expire]);

  useEffect(() => {
    setSession(restoreSession());
  }, []);

  useEffect(() => {
    if (!session) return;
    const timer = window.setTimeout(expire, Math.max(0, Date.parse(session.expires_at) - Date.now()));
    return () => window.clearTimeout(timer);
  }, [session, expire]);

  if (session === undefined) {
    return <main className="initial-loading" aria-label="상담함 불러오는 중"><LoaderCircle className="spinner" /></main>;
  }

  if (session) {
    return <Inbox token={session.token} email={session.email} expire={expire} signOut={signOut} />;
  }

  return <SignIn notice={notice} signedIn={(next) => {
    try {
      sessionStorage.setItem(SESSION_KEY, JSON.stringify(next));
    } catch {
      // The browser still supports the current in-memory session.
    }
    setNotice("");
    setSession(next);
  }} />;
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
    <main className="signin-layout">
      <div className="signin-brand-pane">
        <HelpdeskBrand />
        <div className="signin-mark" aria-hidden="true"><Headphones /></div>
      </div>
      <div className="signin-form-pane">
        <section className="signin-card" aria-labelledby="signin-heading">
          <div className="signin-mobile-brand"><HelpdeskBrand /></div>
          <h1 id="signin-heading">상담원 로그인</h1>
          <p>워크스페이스에 등록된 계정으로 로그인하세요.</p>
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
        </section>
      </div>
    </main>
  );
}
