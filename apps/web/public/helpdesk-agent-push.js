const idPattern = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

function payload(data) {
  if (typeof data?.notification_id !== "string" || !idPattern.test(data.notification_id) ||
      typeof data.workspace_id !== "string" || !idPattern.test(data.workspace_id)) return null;

  return { notification_id: data.notification_id, workspace_id: data.workspace_id };
}

self.addEventListener("push", (event) => {
  let data;
  try {
    data = payload(event.data?.json());
  } catch {
    return;
  }
  if (!data) return;

  event.waitUntil(self.registration.showNotification("Helpdesk 상담 알림", {
    body: "새 활동을 확인하세요.",
    tag: `helpdesk-agent-${data.notification_id}`,
    data,
  }));
});

self.addEventListener("notificationclick", (event) => {
  event.notification.close();
  const data = payload(event.notification.data);
  if (!data) return;

  const url = new URL("/", self.location.origin);
  url.searchParams.set("notification", data.notification_id);
  url.searchParams.set("workspace", data.workspace_id);

  event.waitUntil((async () => {
    const clients = await self.clients.matchAll({ type: "window", includeUncontrolled: true });
    for (const client of clients) {
      const existing = new URL(client.url);
      if (existing.origin !== url.origin || existing.pathname !== "/") continue;

      try {
        const destination = await client.navigate(url.href);
        if (destination) {
          await destination.focus().catch(() => undefined);
          return;
        }
      } catch {
        // The tab may have closed while the notification was being opened.
      }
    }
    return self.clients.openWindow(url.href);
  })());
});
