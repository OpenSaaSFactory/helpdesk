import { Plus, RefreshCw } from "lucide-react";
import { type FormEvent, useCallback, useState } from "react";
import { api, ApiError, type Member } from "./api";
import { DAYS, type Day, type InboxRouting, type OperatingInterval, type RoutingCapacity, type RoutingInbox,
  type Team, type TeamMember, teamRoute, useTeamCatalog } from "./team-routing";
import { useInboxResource } from "./use-inbox-resource";

const dayNames: Record<Day, string> = { sun: "일요일", mon: "월요일", tue: "화요일", wed: "수요일", thu: "목요일", fri: "금요일", sat: "토요일" };
const settingsDays = [...DAYS.slice(1), DAYS[0]];
const emptyRouting: InboxRouting = { default_team_id: null, business_hours: { enabled: false, timezone: null, schedule: {} } };

function report(error: unknown, expire: () => void, setError: (message: string) => void, fallback: string) {
  if (error instanceof ApiError && error.status === 401) expire();
  else setError(fallback);
}

function TeamEditor({ team, members, base, token, expire, reload }: {
  team?: Team; members: Member[]; base: string; token: string; expire: () => void; reload: () => void;
}) {
  const id = team?.id ?? "new";
  const [name, setName] = useState(team?.name ?? "");
  const [autoAssign, setAutoAssign] = useState(team?.auto_assign ?? false);
  const [roster, setRoster] = useState<TeamMember[]>(team?.members ?? []);
  const [pending, setPending] = useState(false);
  const [error, setError] = useState("");
  const [saved, setSaved] = useState(false);

  async function store(archive = false) {
    setPending(true);
    setSaved(false);
    setError("");
    try {
      await api(`${base}/teams${team ? `/${team.id}` : ""}`, { token, method: team ? "PATCH" : "POST",
        body: archive ? { archived: true } : { name, auto_assign: autoAssign, members: roster } });
      if (!team) {
        setName("");
        setRoster([]);
        setAutoAssign(false);
      }
      reload();
      setSaved(true);
    } catch (failure) {
      report(failure, expire, setError, archive ? "진행·보류 상담을 옮기고 기본 팀 설정을 변경한 뒤 보관해 주세요."
        : "팀을 저장하지 못했습니다. 이름과 구성원을 확인해 주세요.");
    } finally {
      setPending(false);
    }
  }

  return (
    <form className="routing-editor" aria-label={team ? `${team.name} 팀 편집` : "새 팀 만들기"}
      onSubmit={(event) => { event.preventDefault(); void store(); }}>
      <label htmlFor={`routing-team-name-${id}`}>팀 이름</label>
      <input id={`routing-team-name-${id}`} data-testid={`routing-team-name-${id}`} required maxLength={120}
        value={name} onChange={(event) => { setName(event.target.value); setSaved(false); }} disabled={pending} />
      <fieldset className="routing-roster" disabled={pending}>
        <legend>팀 구성원</legend>
        {members.map((member) => {
          const entry = roster.find((item) => item.user_id === member.id);
          return (
            <div className="routing-roster-row" key={member.id}>
              <label><input type="checkbox" checked={Boolean(entry)} data-testid={`routing-team-${id}-member-${member.id}`}
                onChange={(event) => {
                  setSaved(false);
                  setRoster((rows) => event.target.checked ? [...rows, { user_id: member.id, auto_assign: true }]
                    : rows.filter((row) => row.user_id !== member.id));
                }} />{member.email}</label>
              {entry && <label><input type="checkbox" checked={entry.auto_assign} aria-label={`${member.email} 자동 배정 허용`}
                onChange={(event) => {
                  setSaved(false);
                  setRoster((rows) => rows.map((row) => row.user_id === member.id ? { ...row, auto_assign: event.target.checked } : row));
                }} />자동 배정 허용</label>}
            </div>
          );
        })}
      </fieldset>
      <label className="routing-toggle">
        <input type="checkbox" checked={autoAssign} disabled={pending} data-testid={`routing-team-${id}-auto`}
          onChange={(event) => { setAutoAssign(event.target.checked); setSaved(false); }} />팀 자동 배정 사용
      </label>
      {error && <p className="form-error" role="alert">{error}</p>}
      {saved && <p className="field-hint" role="status">저장했습니다.</p>}
      <div className="routing-actions">
        {team && <button className="secondary-button" type="button" disabled={pending}
          data-testid={`routing-team-archive-${id}`} onClick={() => void store(true)}>팀 보관</button>}
        <button className="primary-button" type="submit" disabled={pending || !name.trim()} data-testid={`routing-team-save-${id}`}>
          {team ? "팀 저장" : "팀 만들기"}
        </button>
      </div>
    </form>
  );
}

function InboxRoutingEditor({ inbox, teams, base, token, expire, reload }: {
  inbox: RoutingInbox; teams: Team[]; base: string; token: string; expire: () => void; reload: () => void;
}) {
  const current = inbox.routing ?? emptyRouting;
  const [defaultTeam, setDefaultTeam] = useState(current.default_team_id ?? "");
  const [hours, setHours] = useState(current.business_hours);
  const [pending, setPending] = useState(false);
  const [error, setError] = useState("");
  const [saved, setSaved] = useState(false);

  function changeIntervals(day: Day, entries: OperatingInterval[]) {
    setSaved(false);
    setHours((value) => ({ ...value, schedule: { ...value.schedule, [day]: entries } }));
  }

  async function save(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setError("");
    setSaved(false);
    setPending(true);
    try {
      await api(`${base}/inboxes/${inbox.id}/routing`, { token, method: "PATCH", body: {
        default_team_id: defaultTeam || null,
        business_hours: { ...hours, timezone: hours.timezone?.trim() || null },
      } });
      setSaved(true);
      reload();
    } catch (failure) {
      report(failure, expire, setError, "설정을 저장하지 못했습니다. 기본 팀, IANA 시간대와 운영시간 범위의 겹침을 확인해 주세요.");
    } finally {
      setPending(false);
    }
  }

  return (
    <form className="routing-editor" aria-label={`${inbox.name} 배정과 운영시간`} onSubmit={save}>
      <label htmlFor={`routing-default-team-${inbox.id}`}>기본 팀</label>
      <select id={`routing-default-team-${inbox.id}`} data-testid={`routing-default-team-${inbox.id}`} value={defaultTeam} disabled={pending}
        onChange={(event) => { setDefaultTeam(event.target.value); setSaved(false); }}>
        <option value="">일반 대기열</option>
        {teams.filter((team) => !team.archived_at).map((team) => <option key={team.id} value={team.id}>{team.name}</option>)}
      </select>
      <label className="routing-toggle">
        <input type="checkbox" data-testid={`routing-hours-enabled-${inbox.id}`} checked={hours.enabled} disabled={pending}
          onChange={(event) => { setHours({ ...hours, enabled: event.target.checked }); setSaved(false); }} />운영시간 사용
      </label>
      {hours.enabled && <>
        <label htmlFor={`routing-hours-zone-${inbox.id}`}>시간대</label>
        <input id={`routing-hours-zone-${inbox.id}`} data-testid={`routing-hours-zone-${inbox.id}`} autoComplete="off" placeholder="Asia/Seoul"
          required maxLength={100} value={hours.timezone ?? ""} disabled={pending}
          onChange={(event) => { setHours({ ...hours, timezone: event.target.value }); setSaved(false); }} />
        <p className="field-hint" id={`routing-hours-hint-${inbox.id}`}>24시간제로 입력하세요. 자정은 종료 칸에 24:00으로 입력할 수 있습니다.</p>
        <div className="routing-week" aria-describedby={`routing-hours-hint-${inbox.id}`}>
          {settingsDays.map((day) => {
            const entries = hours.schedule[day] ?? [];
            return (
              <fieldset className="routing-day" key={day} disabled={pending}>
                <legend>{dayNames[day]}</legend>
                {entries.map((entry, index) => (
                  <div key={index} className="routing-interval">
                    <input type="text" aria-label={`${dayNames[day]} 구간 ${index + 1} 시작`} value={entry.start} required
                      data-testid={`routing-hours-${inbox.id}-${day}-${index}-start`} placeholder="09:00" inputMode="numeric" maxLength={5}
                      pattern="([01][0-9]|2[0-3]):[0-5][0-9]" onChange={(event) => changeIntervals(day,
                        entries.map((value, position) => position === index ? { ...value, start: event.target.value } : value))} />
                    <span aria-hidden="true">–</span>
                    <input type="text" aria-label={`${dayNames[day]} 구간 ${index + 1} 종료`} value={entry.end} required
                      data-testid={`routing-hours-${inbox.id}-${day}-${index}-end`} placeholder="18:00" inputMode="numeric" maxLength={5}
                      pattern="(([01][0-9]|2[0-3]):[0-5][0-9]|24:00)" onChange={(event) => changeIntervals(day,
                        entries.map((value, position) => position === index ? { ...value, end: event.target.value } : value))} />
                    <button type="button" className="secondary-button" aria-label={`${dayNames[day]} 구간 ${index + 1} 삭제`}
                      onClick={() => changeIntervals(day, entries.filter((_, position) => position !== index))}>삭제</button>
                  </div>
                ))}
                {entries.length === 0 && <span className="field-hint">운영 안 함</span>}
                <button type="button" className="secondary-button routing-add-interval" disabled={entries.length >= 24}
                  data-testid={`routing-hours-${inbox.id}-${day}-add`}
                  onClick={() => changeIntervals(day, [...entries, { start: "09:00", end: "18:00" }])}>
                  <Plus size={14} aria-hidden="true" />구간 추가
                </button>
              </fieldset>
            );
          })}
        </div>
      </>}
      {error && <p className="form-error" role="alert">{error}</p>}
      {saved && <p className="field-hint" role="status">저장했습니다.</p>}
      <button className="primary-button" type="submit" disabled={pending} data-testid={`routing-inbox-save-${inbox.id}`}>상담함 설정 저장</button>
    </form>
  );
}

function CapacityEditor({ members, capacities, base, token, expire, reload }: {
  members: Member[]; capacities: RoutingCapacity[]; base: string; token: string; expire: () => void; reload: () => void;
}) {
  const [user, setUser] = useState("");
  const [capacity, setCapacity] = useState("");
  const [pending, setPending] = useState(false);
  const [error, setError] = useState("");
  const [saved, setSaved] = useState(false);
  const valid = capacity !== "" && Number.isInteger(Number(capacity)) && Number(capacity) >= 0 && Number(capacity) <= 100;

  async function save(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!user || !valid) return;

    setPending(true);
    setError("");
    setSaved(false);
    try {
      await api(`${base}/routing_capacity/${user}`, { method: "PATCH", token, body: { capacity: Number(capacity) } });
      setSaved(true);
      reload();
    } catch (failure) {
      report(failure, expire, setError, "처리 한도를 저장하지 못했습니다.");
    } finally {
      setPending(false);
    }
  }

  return (
    <form className="routing-editor" aria-label="상담원별 자동 배정 처리 한도" onSubmit={save}>
      <label htmlFor="routing-capacity-member">상담원</label>
      <select id="routing-capacity-member" data-testid="routing-capacity-member" value={user} required disabled={pending} onChange={(event) => {
        const userId = event.target.value;
        setUser(userId);
        setCapacity(String(capacities.find((entry) => entry.user_id === userId)?.capacity ?? 5));
        setError("");
        setSaved(false);
      }}>
        <option value="">상담원 선택</option>
        {members.map((member) => <option key={member.id} value={member.id}>{member.email}</option>)}
      </select>
      <label htmlFor="routing-capacity-value">동시 처리 한도</label>
      <input id="routing-capacity-value" data-testid="routing-capacity-value" type="number" min={0} max={100} step={1}
        value={capacity} required disabled={pending || !user} onChange={(event) => { setCapacity(event.target.value); setSaved(false); }} />
      {error && <p className="form-error" role="alert">{error}</p>}
      {saved && <p className="field-hint" role="status">저장했습니다.</p>}
      <button className="primary-button" type="submit" data-testid="routing-capacity-save" disabled={pending || !user || !valid}>처리 한도 저장</button>
    </form>
  );
}

export function TeamRoutingSettings({ workspaceId, token, expire, inboxes, reloadInboxes, revision }: {
  workspaceId: string; token: string; expire: () => void; inboxes: RoutingInbox[]; reloadInboxes: () => void; revision: number;
}) {
  const [localRevision, setLocalRevision] = useState(0);
  const base = teamRoute(workspaceId);
  const reload = () => setLocalRevision((value) => value + 1);
  const catalog = useTeamCatalog(workspaceId, token, revision + localRevision, expire);
  const loadMembers = useCallback(async (signal: AbortSignal) => (await api<{ members: Member[] }>(`${base}/members`, { token, signal })).members, [base, token]);
  const members = useInboxResource(workspaceId, revision + localRevision, loadMembers, expire);
  const roster = members.value;
  const routing = catalog.value;

  return (
    <section className="channel-card team-routing-settings" aria-labelledby="team-routing-heading">
      <div className="settings-heading">
        <h2 id="team-routing-heading">팀 배정·운영시간</h2>
        <button type="button" className="icon-button" aria-label="팀 설정 새로고침" onClick={reload}>
          <RefreshCw size={16} aria-hidden="true" />
        </button>
      </div>
      {(catalog.failed || members.failed) && <p className="form-error" role="alert">팀 설정을 불러오지 못했습니다.</p>}
      {(catalog.loading || members.loading) && <p className="field-hint" role="status">팀 설정을 불러오는 중입니다.</p>}
      {routing && roster && <>
        <details className="routing-settings-details">
          <summary>새 팀 만들기</summary>
          <TeamEditor members={roster} base={base} token={token} expire={expire} reload={reload} />
        </details>
        {routing.teams.map((team) => team.archived_at ? (
          <p className="field-hint" key={team.id}>{team.name} · 보관됨</p>
        ) : (
          <details className="routing-settings-details" key={team.id}>
            <summary>{team.name}</summary>
            <TeamEditor key={JSON.stringify(team)} team={team} members={roster} base={base} token={token} expire={expire} reload={reload} />
          </details>
        ))}
        {inboxes.map((inbox) => (
          <details className="routing-settings-details" key={inbox.id}>
            <summary>{inbox.name} 상담함 설정</summary>
            <InboxRoutingEditor inbox={inbox} teams={routing.teams} base={base} token={token} expire={expire} reload={reloadInboxes} />
          </details>
        ))}
        {routing.capacities && <details className="routing-settings-details">
          <summary>상담원별 자동 배정 처리 한도</summary>
          <CapacityEditor members={roster} capacities={routing.capacities} base={base} token={token} expire={expire} reload={reload} />
        </details>}
      </>}
    </section>
  );
}
