import { useEffect, useState } from "react";
import { api, ApiError } from "./api";

const WORKER_PATH = "/helpdesk-agent-push.js";
const STORAGE_KEY = "helpdesk.agent-web-push";
const SUBSCRIPTIONS_PATH = "/agent/web_push/subscriptions";

type BrowserBinding = { id: string; session: string; account: string };

function supported() {
  return window.isSecureContext && "serviceWorker" in navigator &&
    "PushManager" in window && "Notification" in window;
}

async function fingerprint(value: string) {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
  return Array.from(new Uint8Array(digest), (byte) => byte.toString(16).padStart(2, "0")).join("");
}

function accountFingerprint(email: string) {
  return fingerprint(email.trim().toLowerCase());
}

function readBinding(): BrowserBinding | undefined {
  try {
    const value = JSON.parse(localStorage.getItem(STORAGE_KEY) ?? "null") as BrowserBinding | null;
    if (typeof value?.id === "string" && typeof value.session === "string" && typeof value.account === "string") return value;
  } catch {
    // Browser storage may be disabled.
  }
}

function storeBinding(value?: BrowserBinding) {
  try {
    if (value) localStorage.setItem(STORAGE_KEY, JSON.stringify(value));
    else localStorage.removeItem(STORAGE_KEY);
  } catch {
    // The server can still revoke this session's subscription on sign-out.
  }
}

async function currentSubscription() {
  const registration = await navigator.serviceWorker.getRegistration("/");
  if (registration?.active && new URL(registration.active.scriptURL).pathname === WORKER_PATH) {
    return registration.pushManager.getSubscription();
  }
}

function usesKey(subscription: PushSubscription, publicKey: string) {
  const configured = subscription.options.applicationServerKey;
  if (!configured) return false;

  const activeKey = btoa(String.fromCharCode(...new Uint8Array(configured)))
    .replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
  return activeKey === publicKey.replace(/=+$/, "");
}

async function revokeBinding(binding: BrowserBinding, token: string, signal?: AbortSignal) {
  try {
    await api(SUBSCRIPTIONS_PATH + "/" + encodeURIComponent(binding.id), { token, method: "DELETE", signal });
  } catch (error) {
    if (!(error instanceof ApiError && error.status === 404)) throw error;
  }
}

async function unsubscribeBinding(binding: BrowserBinding) {
  const subscription = await currentSubscription();
  const saved = readBinding();
  if (saved && (saved.id !== binding.id || saved.account !== binding.account)) return;

  storeBinding();
  await subscription?.unsubscribe();
}

export async function removeBrowserPushOnSignOut(token: string, email: string, signal: AbortSignal) {
  if (!supported()) return;

  const account = await accountFingerprint(email);
  const binding = readBinding();
  if (binding?.account !== account) return;

  void unsubscribeBinding(binding).catch(() => undefined);
  await revokeBinding(binding, token, signal);
}

export function useAgentBrowserPush(token: string, email: string, expire: () => void) {
  const [configuration, setConfiguration] = useState<string | null>();
  const [permission, setPermission] = useState<NotificationPermission>();
  const [binding, setBinding] = useState<BrowserBinding>();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");

  useEffect(() => {
    const controller = new AbortController();
    void api<{ public_key: string | null }>("/agent/web_push", { token, signal: controller.signal })
      .then(({ public_key }) => {
        if (!controller.signal.aborted) setConfiguration(public_key);
      })
      .catch((error: unknown) => {
        if (controller.signal.aborted) return;
        if (error instanceof ApiError && error.status === 401) expire();
        else setError("브라우저 알림 설정을 불러오지 못했습니다.");
      });
    return () => controller.abort();
  }, [token, expire]);

  useEffect(() => {
    if (!supported() || configuration === undefined) return;

    const controller = new AbortController();
    async function sync(event?: Event) {
      setPermission(Notification.permission);
      try {
        const [account, session] = await Promise.all([accountFingerprint(email), fingerprint(token)]);
        const subscription = await currentSubscription();
        if (controller.signal.aborted) return;

        const saved = readBinding();
        if (!subscription || (saved && saved.account !== account)) {
          setBinding(undefined);
          return;
        }
        if (!saved) return;

        if (configuration && !usesKey(subscription, configuration)) {
          setBinding(undefined);
          return;
        }

        setBinding(saved);
        if (event || saved.session === session || !configuration || Notification.permission !== "granted") return;

        const { id } = await api<{ id: string }>(SUBSCRIPTIONS_PATH, {
          token, method: "POST", body: subscription.toJSON(), signal: controller.signal,
        });
        if (controller.signal.aborted) return;
        const next = { id, account, session };
        storeBinding(next);
        setBinding(next);
      } catch (error) {
        if (controller.signal.aborted) return;
        if (error instanceof ApiError && error.status === 401) expire();
        else setError("브라우저 알림을 다시 연결하지 못했습니다.");
      }
    }

    void sync();
    window.addEventListener("focus", sync);
    window.addEventListener("storage", sync);
    return () => {
      controller.abort();
      window.removeEventListener("focus", sync);
      window.removeEventListener("storage", sync);
    };
  }, [configuration, email, expire, token]);

  async function enable() {
    if (!configuration || !supported() || busy) return;

    setBusy(true);
    setError("");
    let created: PushSubscription | undefined;
    try {
      const granted = await Notification.requestPermission();
      setPermission(granted);
      if (granted !== "granted") return;

      const [account, session] = await Promise.all([accountFingerprint(email), fingerprint(token)]);
      await navigator.serviceWorker.register(WORKER_PATH);
      const registration = await navigator.serviceWorker.ready;
      let subscription = await registration.pushManager.getSubscription();
      if (subscription && !usesKey(subscription, configuration)) {
        const saved = readBinding();
        if (saved && saved.account !== account) {
          setError("이 브라우저의 알림 구독을 연결할 수 없습니다.");
          return;
        }
        await subscription.unsubscribe();
        subscription = null;
      }
      if (!subscription) {
        created = await registration.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: configuration });
        subscription = created;
      }
      const { id } = await api<{ id: string }>(SUBSCRIPTIONS_PATH, {
        token, method: "POST", body: subscription.toJSON(),
      });
      const next = { id, account, session };
      storeBinding(next);
      setBinding(next);
    } catch (error) {
      await created?.unsubscribe().catch(() => undefined);
      if (error instanceof ApiError && error.status === 401) expire();
      else if (error instanceof ApiError && error.status === 422) {
        setError("이 브라우저의 알림 구독을 연결할 수 없습니다.");
      } else {
        setError("브라우저 알림을 켜지 못했습니다. 잠시 후 다시 시도해 주세요.");
      }
    } finally {
      setBusy(false);
    }
  }

  async function disable() {
    if (!binding || busy) return;

    setBusy(true);
    setError("");
    try {
      await revokeBinding(binding, token);
      await unsubscribeBinding(binding).catch(() => undefined);
      setBinding(undefined);
    } catch (error) {
      if (error instanceof ApiError && error.status === 401) {
        expire();
      } else {
        setError("브라우저 알림을 끄지 못했습니다. 다시 시도해 주세요.");
      }
    } finally {
      setBusy(false);
    }

  }

  return {
    configured: configuration === undefined ? undefined : Boolean(configuration),
    supported: permission !== undefined,
    blocked: permission === "denied",
    enabled: Boolean(binding && permission === "granted"),
    canDisable: Boolean(binding),
    busy,
    error,
    enable,
    disable,
  };
}
