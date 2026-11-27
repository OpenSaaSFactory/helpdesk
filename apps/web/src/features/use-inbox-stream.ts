import { useEffect, useState } from "react";

export type ConnectionState = "connecting" | "connected" | "reconnecting";

const RETRY_MAX_MS = 20_000;
const HEARTBEAT_LIMIT_MS = 10_000;

export function useInboxStream(token: string, workspaceId: string, sync: () => void) {
  const [connection, setConnection] = useState<ConnectionState>("connecting");

  useEffect(() => {
    if (!workspaceId) return;

    const endpoint = new URL("/cable", location.href);
    endpoint.protocol = location.protocol === "https:" ? "wss:" : "ws:";
    const identifier = JSON.stringify({
      channel: "HelpdeskChannel",
      audience: "agent",
      workspace_id: workspaceId,
    });
    const notificationIdentifier = JSON.stringify({
      channel: "HelpdeskChannel",
      audience: "agent_notifications",
      workspace_id: workspaceId,
    });
    let ws: WebSocket | undefined;
    let stopped = false;
    let retry = 1000;
    let reconnectTimer: number | undefined;
    let syncTimer: number | undefined;
    let lastActivity = Date.now();
    let subscribed = false;

    function scheduleSync() {
      window.clearTimeout(syncTimer);
      syncTimer = window.setTimeout(sync, 75);
    }

    function connect() {
      if (stopped) return;

      const socket = new WebSocket(endpoint, ["actioncable-v1-json", `helpdesk.session.${token}`]);
      ws = socket;
      lastActivity = Date.now();
      socket.onmessage = (event) => {
        if (socket !== ws || stopped) return;
        lastActivity = Date.now();
        let frame: { type?: string; identifier?: string; message?: { type?: string } };
        try {
          frame = JSON.parse(String(event.data));
        } catch {
          return;
        }

        if (frame.type === "welcome") {
          socket.send(JSON.stringify({ command: "subscribe", identifier }));
          socket.send(JSON.stringify({ command: "subscribe", identifier: notificationIdentifier }));
        } else if (frame.type === "confirm_subscription" && frame.identifier === identifier) {
          retry = 1000;
          subscribed = true;
          setConnection("connected");
          scheduleSync();
        } else if (frame.type === "confirm_subscription" && frame.identifier === notificationIdentifier) {
          scheduleSync();
        } else if (frame.type === "reject_subscription" && frame.identifier === identifier) {
          socket.close();
        } else if (
          (frame.identifier === identifier &&
            (frame.message?.type === "message.created" || frame.message?.type === "conversation.changed" ||
              frame.message?.type === "conversation.timeline_changed" || frame.message?.type === "conversation.tags_changed" ||
              frame.message?.type === "workspace.tags_changed" || frame.message?.type === "workspace.routing_changed")) ||
          (frame.identifier === notificationIdentifier &&
            (frame.message?.type === "notification.changed" || frame.message?.type === "conversation.read_changed"))
        ) {
          scheduleSync();
        }
      };
      socket.onclose = () => {
        if (socket !== ws || stopped) return;
        subscribed = false;
        setConnection("reconnecting");
        reconnectTimer = window.setTimeout(connect, retry + Math.random() * 250);
        retry = Math.min(retry * 2, RETRY_MAX_MS);
      };
    }

    function checkConnection() {
      if (document.visibilityState !== "visible") return;
      sync();
      if (Date.now() - lastActivity > HEARTBEAT_LIMIT_MS) ws?.close();
    }

    setConnection("connecting");
    connect();
    const heartbeat = window.setInterval(() => {
      if (Date.now() - lastActivity > HEARTBEAT_LIMIT_MS) ws?.close();
      if (!subscribed && document.visibilityState === "visible") sync();
    }, HEARTBEAT_LIMIT_MS);
    const reconcile = window.setInterval(() => {
      if (subscribed && document.visibilityState === "visible") sync();
    }, 30_000);
    document.addEventListener("visibilitychange", checkConnection);

    return () => {
      stopped = true;
      window.clearInterval(heartbeat);
      window.clearInterval(reconcile);
      window.clearTimeout(reconnectTimer);
      window.clearTimeout(syncTimer);
      document.removeEventListener("visibilitychange", checkConnection);
      ws?.close();
    };
  }, [token, workspaceId, sync]);

  return connection;
}
