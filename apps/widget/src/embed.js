(() => {
  "use strict";

  const script = document.currentScript;
  const inbox = script?.dataset.inboxId?.trim().toLowerCase();
  if (!/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(inbox ?? "")) return;
  if (!["http:", "https:"].includes(location.protocol)) return;

  const base = new URL("./", script.src);
  const frameUrl = new URL("frame/", base);
  frameUrl.hash = new URLSearchParams({ inbox, parent: location.origin }).toString();
  const storageKey = `opensaasfactory.helpdesk:${base.origin}:${inbox}`;
  const protocol = "opensaasfactory.helpdesk";
  const registry = Symbol.for("opensaasfactory.helpdesk.widgets");
  const widgets = window[registry] ??= new Map();

  function widgetFor(inboxId) {
    const widget = widgets.get(String(inboxId).trim().toLowerCase());
    if (!widget) throw new Error("Wait for the Helpdesk widget to be ready.");
    return widget;
  }

  window.HelpdeskWidget ??= Object.freeze({
    identify(inboxId, getIdentityToken) {
      if (typeof getIdentityToken !== "function") {
        throw new TypeError("Provide a function that fetches a signed Helpdesk identity token.");
      }
      widgetFor(inboxId).setIdentity(getIdentityToken);
    },
    clearIdentity(inboxId) {
      widgetFor(inboxId).setIdentity(null);
    },
  });

  function mount() {
    const existing = document.querySelectorAll("[data-helpdesk-widget]");
    if (Array.from(existing).some(element => element.dataset.helpdeskWidget === storageKey)) return;

    const host = document.createElement("div");
    host.dataset.helpdeskWidget = storageKey;
    const shadow = host.attachShadow({ mode: "open" });
    const style = document.createElement("link");
    style.rel = "stylesheet";
    style.href = new URL("embed.css", base).href;

    const trigger = document.createElement("button");
    trigger.type = "button";
    trigger.className = "launcher";
    trigger.setAttribute("aria-expanded", "false");
    trigger.setAttribute("aria-controls", "panel");
    trigger.setAttribute("aria-label", "고객 지원 문의하기");
    trigger.setAttribute("data-helpdesk-launcher", "");
    const icon = document.createElement("span");
    icon.className = "launcher-icon";
    icon.setAttribute("aria-hidden", "true");
    const label = document.createElement("span");
    label.textContent = "문의하기";
    trigger.append(icon, label);

    const frame = document.createElement("iframe");
    frame.id = "panel";
    frame.className = "panel";
    frame.title = "Helpdesk 대화";
    frame.hidden = true;
    frame.referrerPolicy = "no-referrer";
    frame.sandbox = "allow-scripts allow-same-origin allow-forms";

    let started = false;
    let ready = false;
    let session = readSession();
    let getIdentityToken = null;
    let generation = 0;

    function readSession() {
      try {
        const saved = JSON.parse(localStorage.getItem(storageKey));
        return validSession(saved) ? saved : null;
      } catch {
        return null;
      }
    }

    function validSession(value) {
      return value && typeof value.token === "string" && typeof value.expires_at === "string"
        && /^[A-Za-z0-9_-]{43}$/.test(value.token) && Date.parse(value.expires_at) > Date.now();
    }

    function storeSession(value) {
      session = validSession(value) ? value : null;
      try {
        if (session) localStorage.setItem(storageKey, JSON.stringify(session));
        else localStorage.removeItem(storageKey);
      } catch {
        // The widget also works in a single page when storage is unavailable.
      }
    }

    function send(type, data = {}) {
      frame.contentWindow?.postMessage({ protocol, type, ...data }, frameUrl.origin);
    }

    function identityState() {
      return { generation, member: Boolean(getIdentityToken), session: getIdentityToken ? null : session };
    }

    function setIdentity(provider) {
      if (!provider && !getIdentityToken) return;
      getIdentityToken = provider;
      generation += 1;
      if (ready) send("identity", identityState());
    }

    async function sendProof(id, requestedGeneration) {
      const provider = getIdentityToken;
      if (!provider || requestedGeneration !== generation || typeof id !== "string") return;
      try {
        const proof = await provider();
        if (requestedGeneration !== generation) return;
        if (typeof proof !== "string" || !proof || proof.length > 16384) {
          throw new Error("No signed member identity was provided.");
        }
        send("proof-result", { generation, id, proof });
      } catch {
        if (requestedGeneration === generation) send("proof-result", { generation, id });
      }
    }

    function show(open, returnFocus = true) {
      frame.hidden = !open;
      trigger.setAttribute("aria-expanded", String(open));
      trigger.setAttribute("aria-label", open ? "고객 지원 대화 닫기" : "고객 지원 문의하기");
      label.textContent = open ? "닫기" : "문의하기";

      if (open && !started) {
        started = true;
        frame.src = frameUrl.href;
        shadow.append(frame);
      } else if (ready) {
        send("visibility", { open });
      }

      if (!open && returnFocus) trigger.focus();
    }

    window.addEventListener("message", event => {
      if (event.source !== frame.contentWindow || event.origin !== frameUrl.origin) return;
      const message = event.data;
      if (message?.protocol !== protocol) return;

      if (message.type === "ready") {
        ready = true;
        send("init", { ...identityState(), open: !frame.hidden });
      } else if (ready && message.type === "session") {
        if (!getIdentityToken && (message.generation ?? 0) === generation) storeSession(message.session);
      } else if (ready && message.type === "proof-request") {
        void sendProof(message.id, message.generation);
      } else if (ready && message.type === "close") {
        show(false);
      }
    });

    trigger.addEventListener("click", () => show(frame.hidden));
    shadow.append(style, trigger);
    document.body.append(host);
    widgets.set(inbox, { setIdentity });
    window.dispatchEvent(new CustomEvent("helpdesk:ready", { detail: { inboxId: inbox } }));
  }

  if (document.body) mount();
  else document.addEventListener("DOMContentLoaded", mount, { once: true });
})();
