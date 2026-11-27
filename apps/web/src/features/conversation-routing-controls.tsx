import { AlarmClock, UsersRound } from "lucide-react";
import { type FormEvent, useRef, useState } from "react";
import type { Conversation } from "./api";
import { localMinute, snoozeInstants, type Team } from "./team-routing";

export function ConversationRoutingControls({ conversation, teams, busy, update }: {
  conversation: Conversation;
  teams?: Team[];
  busy: boolean;
  update: (fields: { team_id?: string | null; snoozed_until?: string | null }) => Promise<boolean>;
}) {
  const timeZone = conversation.routing_timezone ?? "UTC";
  const schedule = useRef<HTMLDetailsElement>(null);
  const [local, setLocal] = useState("");
  const [choice, setChoice] = useState("");
  const alternatives = snoozeInstants(local, timeZone);
  const selected = alternatives.length === 1 ? alternatives[0].iso : choice;
  const valid = Boolean(selected && Date.parse(selected) > Date.now());
  const current = conversation.snoozed_until ? new Date(conversation.snoozed_until) : null;
  const formatted = current ? new Intl.DateTimeFormat("ko-KR", {
    timeZone, month: "long", day: "numeric", hour: "2-digit", minute: "2-digit", timeZoneName: "shortOffset",
  }).format(current) : "";
  const activeTeams = teams?.filter((team) => !team.archived_at) ?? [];
  const archived = teams?.find((team) => team.id === conversation.team_id && team.archived_at);

  async function save(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!valid) return;

    if (await update({ snoozed_until: selected }) && schedule.current) schedule.current.open = false;
  }

  async function clear() {
    if (await update({ snoozed_until: null }) && schedule.current) schedule.current.open = false;
  }

  return (
    <div className="detail-routing">
      {(activeTeams.length > 0 || conversation.team_id) && (
        <label className="assign-control">
          <UsersRound size={16} aria-hidden="true" /><span className="sr-only">배정 팀</span>
          <select aria-label="배정 팀" data-testid="conversation-team-select" disabled={busy || !teams}
            value={conversation.team_id ?? ""} onChange={(event) => void update({ team_id: event.target.value || null })}>
            <option value="">팀 없음</option>
            {archived && <option value={archived.id} disabled>{archived.name} (보관)</option>}
            {activeTeams.map((team) => <option key={team.id} value={team.id}>{team.name}</option>)}
          </select>
        </label>
      )}
      {conversation.status === "open" && (
        <details className="snooze-controls" ref={schedule} onToggle={(event) => {
          if (event.currentTarget.open) {
            setLocal(localMinute(current ?? new Date(Date.now() + 60 * 60 * 1000), timeZone));
            setChoice(current?.toISOString() ?? "");
          }
        }}>
          <summary className="secondary-button" data-testid="conversation-snooze"><AlarmClock size={16} aria-hidden="true" />
            {current ? "보류 관리" : "보류"}
          </summary>
          <form className="snooze-form" aria-label="상담 보류 예약" onSubmit={save}>
            <label htmlFor="snooze-local">다시 볼 시각 · {timeZone}</label>
            <input id="snooze-local" type="datetime-local" data-testid="snooze-local" disabled={busy} value={local} required
              onChange={(event) => { setLocal(event.target.value); setChoice(""); }} />
            {alternatives.length > 1 && (
              <label>UTC 오프셋
                <select value={choice} onChange={(event) => setChoice(event.target.value)} data-testid="snooze-offset" required disabled={busy}>
                  <option value="">오프셋 선택</option>
                  {alternatives.map(({ iso, offset }) => <option key={iso} value={iso}>{offset}</option>)}
                </select>
              </label>
            )}
            {local && alternatives.length === 0 && <p className="field-hint" role="status">이 시간대에 존재하는 날짜와 시각을 입력해 주세요.</p>}
            {selected && !valid && <p className="field-hint" role="status">현재보다 이후 시각을 선택해 주세요.</p>}
            <div className="routing-actions">
              {current && <button className="secondary-button" type="button" disabled={busy}
                data-testid="snooze-clear" onClick={() => void clear()}>보류 해제</button>}
              <button className="primary-button" type="submit" disabled={!valid || busy} data-testid="snooze-save">보류 저장</button>
            </div>
          </form>
        </details>
      )}
      {formatted && <time dateTime={conversation.snoozed_until ?? undefined} className="snoozed-until" data-testid="snoozed-until">{formatted}까지 보류</time>}
    </div>
  );
}
