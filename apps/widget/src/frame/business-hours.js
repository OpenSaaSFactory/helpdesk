export function showOperatingHours(element, hours, received) {
  if (hours?.open !== false) {
    element.hidden = true;
    element.textContent = "";
    return;
  }

  const text = received ? "문의가 접수됐어요. 운영시간에 확인하겠습니다." : "지금은 운영시간이 아니에요. 문의를 남기면 운영시간에 확인하겠습니다.";
  const next = new Date(hours.next_open_at ?? NaN);
  element.textContent = text;
  if (Number.isFinite(next.getTime()) && typeof hours.timezone === "string") {
    const opening = new Intl.DateTimeFormat("ko-KR", {
      timeZone: hours.timezone, weekday: "short", month: "long", day: "numeric", hour: "numeric", minute: "2-digit",
      timeZoneName: "shortOffset",
    }).format(next);
    element.textContent = `${text} 다음 운영 시작 ${opening}`;
  }
  element.hidden = false;
}
