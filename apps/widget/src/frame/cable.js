export function subscribeToConversation(token, refresh, setConnected) {
  const url = new URL("/cable", location.href);
  url.protocol = location.protocol === "https:" ? "wss:" : "ws:";
  const identifier = JSON.stringify({ channel: "HelpdeskChannel", audience: "visitor" });

  let socket;
  let retryTimer;
  let watchdog;
  let stopped = false;
  let delay = 1000;

  function reconnect() {
    if (stopped) return;
    clearTimeout(watchdog);
    setConnected(false);
    retryTimer = setTimeout(connect, delay);
    delay = Math.min(delay * 2, 10000);
  }

  function connect() {
    try {
      socket = new WebSocket(url, ["actioncable-v1-json", `helpdesk.session.${token}`]);
    } catch {
      reconnect();
      return;
    }

    const current = socket;
    function watch() {
      clearTimeout(watchdog);
      watchdog = setTimeout(() => current.close(), 12000);
    }

    watch();
    current.addEventListener("message", event => {
      if (stopped || typeof event.data !== "string") return;
      let data;
      try {
        data = JSON.parse(event.data);
      } catch {
        return;
      }
      if (!data || typeof data !== "object") return;
      watch();

      if (data.type === "welcome") {
        current.send(JSON.stringify({ command: "subscribe", identifier }));
      } else if (data.type === "confirm_subscription" && data.identifier === identifier) {
        delay = 1000;
        setConnected(true);
        refresh();
      } else if (data.type === "reject_subscription") {
        refresh();
        current.close();
      } else if (data.type === "disconnect") {
        current.close();
      } else if (data.identifier === identifier
          && ["message.created", "conversation.changed"].includes(data.message?.type)) {
        refresh();
      }
    });
    current.addEventListener("close", reconnect, { once: true });
  }

  connect();
  return () => {
    stopped = true;
    clearTimeout(retryTimer);
    clearTimeout(watchdog);
    socket?.close();
  };
}
