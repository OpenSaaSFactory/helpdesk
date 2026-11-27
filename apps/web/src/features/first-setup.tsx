import { ArrowRight, LoaderCircle } from "lucide-react";
import { type FormEvent, useState } from "react";
import { api, ApiError, type Session } from "./api";
import { type AgentSession, validNewPassword } from "./agent-session";
import { AuthLayout } from "./auth-layout";

export function FirstSetup({ completed, alreadyConfigured }: {
  completed: (session: AgentSession) => void;
  alreadyConfigured: () => void;
}) {
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (busy) return;
    const data = new FormData(event.currentTarget);
    const email = String(data.get("email") ?? "").trim();
    const password = String(data.get("password") ?? "");
    if (!validNewPassword(password)) {
      setError("비밀번호는 12자 이상, UTF-8 기준 72바이트 이하여야 합니다.");
      return;
    }

    setBusy(true);
    setError("");
    try {
      const result = await api<Session & { workspace_id: string }>("/setup", {
        method: "POST",
        body: {
          setup_token: String(data.get("setup_token") ?? "").trim(),
          workspace_name: String(data.get("workspace_name") ?? "").trim(),
          email,
          password,
        },
      });
      completed({ token: result.token, expires_at: result.expires_at, email, workspaceId: result.workspace_id });
    } catch (failure) {
      if (failure instanceof ApiError && failure.status === 409) {
        alreadyConfigured();
      } else {
        setError(failure instanceof ApiError && failure.status === 401
          ? "설치할 때 지정한 설정 토큰을 확인해 주세요."
          : "초기 설정을 완료하지 못했습니다. 입력 내용을 확인하고 다시 시도해 주세요.");
      }
    } finally {
      setBusy(false);
    }
  }

  return (
    <AuthLayout title="Helpdesk 초기 설정" description="관리자 계정과 첫 웹 상담함을 만드세요.">
      <form onSubmit={submit}>
        <label htmlFor="setup-token">설정 토큰</label>
        <input id="setup-token" name="setup_token" type="password" autoComplete="off" spellCheck={false}
          data-testid="setup-token" required />
        <label htmlFor="setup-workspace-name">워크스페이스 이름</label>
        <input id="setup-workspace-name" name="workspace_name" autoComplete="organization" maxLength={120}
          data-testid="setup-workspace-name" required />
        <label htmlFor="setup-email">관리자 이메일</label>
        <input id="setup-email" name="email" type="email" autoComplete="username" maxLength={254}
          data-testid="setup-email" required />
        <label htmlFor="setup-password">관리자 비밀번호</label>
        <input id="setup-password" name="password" type="password" autoComplete="new-password" minLength={12}
          data-testid="setup-password" aria-describedby="setup-password-hint" required />
        <p className="field-hint" id="setup-password-hint">12자 이상으로 입력하세요.</p>
        {error && <p className="form-error" role="alert">{error}</p>}
        <button className="primary-button" type="submit" data-testid="setup-submit" disabled={busy}>
          {busy ? "설정 중" : "초기 설정 완료"}
          {busy ? <LoaderCircle size={17} className="spinner" /> : <ArrowRight size={17} />}
        </button>
      </form>
    </AuthLayout>
  );
}
