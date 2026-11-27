import type { Session } from "./api";

export type AgentSession = Session & { email: string; workspaceId?: string };

const SESSION_KEY = "helpdesk.agent-session";

export function restoreAgentSession(): AgentSession | null {
  try {
    const session = JSON.parse(sessionStorage.getItem(SESSION_KEY) ?? "null") as AgentSession | null;
    if (session && typeof session.token === "string" && typeof session.email === "string" &&
        Date.parse(session.expires_at) > Date.now()) return session;
  } catch {
    // Storage may be disabled or contain a past format.
  }
  return null;
}

export function storeAgentSession(session: AgentSession | null): boolean {
  try {
    if (session) sessionStorage.setItem(SESSION_KEY, JSON.stringify(session));
    else sessionStorage.removeItem(SESSION_KEY);
    return true;
  } catch {
    // The current tab can still use an in-memory session.
    return false;
  }
}

export function validNewPassword(password: string): boolean {
  return Array.from(password).length >= 12 && new TextEncoder().encode(password).length <= 72 &&
    !password.includes("\0");
}
