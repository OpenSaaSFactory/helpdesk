import { useCallback } from "react";
import { api } from "./api";
import { useInboxResource } from "./use-inbox-resource";

export type TeamMember = { user_id: string; auto_assign: boolean };
export type Team = { id: string; name: string; auto_assign: boolean; archived_at: string | null; members: TeamMember[] };
export type RoutingCapacity = { user_id: string; capacity: number };
export type TeamCatalog = { teams: Team[]; capacities?: RoutingCapacity[] };
export type OperatingInterval = { start: string; end: string };
export const DAYS = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"] as const;
export type Day = typeof DAYS[number];
export type BusinessHours = {
  enabled: boolean;
  timezone: string | null;
  schedule: Partial<Record<Day, OperatingInterval[]>>;
};
export type InboxRouting = { default_team_id: string | null; business_hours: BusinessHours };
export type RoutingInbox = { id: string; name: string; routing?: InboxRouting };

export function teamRoute(workspaceId: string) {
  return `/workspaces/${encodeURIComponent(workspaceId)}`;
}

export function useTeamCatalog(workspaceId: string, token: string, revision: number, expire: () => void) {
  const load = useCallback((signal: AbortSignal) => api<TeamCatalog>(`${teamRoute(workspaceId)}/teams`, { token, signal }), [workspaceId, token]);
  return useInboxResource(workspaceId, revision, load, expire);
}

export function localMinute(instant: Date, timeZone: string) {
  const formatter = new Intl.DateTimeFormat("en-CA", {
    timeZone, year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit", hourCycle: "h23",
  });
  const parts = Object.fromEntries(formatter.formatToParts(instant).map(({ type, value }) => [type, value]));
  return `${parts.year}-${parts.month}-${parts.day}T${parts.hour}:${parts.minute}`;
}

export function snoozeInstants(value: string, timeZone: string) {
  if (!/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$/.test(value)) return [];

  const wallTime = Date.parse(value + ":00Z");
  if (!Number.isFinite(wallTime)) return [];

  const candidates = new Set<number>();
  const hour = 60 * 60 * 1000;
  for (let delta = -36; delta <= 36; delta += 6) {
    const probe = wallTime + delta * hour;
    const offset = Date.parse(localMinute(new Date(probe), timeZone) + ":00Z") - probe;
    const instant = wallTime - offset;
    if (value === localMinute(new Date(instant), timeZone)) candidates.add(instant);
  }

  const offsetFormat = new Intl.DateTimeFormat("en", { timeZone, timeZoneName: "longOffset" });
  return [...candidates].sort((left, right) => left - right).map((instant) => {
    const date = new Date(instant);
    const offset = offsetFormat.formatToParts(date).find(({ type }) => type === "timeZoneName")?.value;
    return { iso: date.toISOString(), offset: offset?.replace("GMT", "UTC") ?? "UTC" };
  });
}
