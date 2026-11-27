import { createHash, createHmac, timingSafeEqual } from "node:crypto";

const accountPattern = /^[A-Za-z0-9_-]{1,100}$/;
const phonePattern = /^\+?[0-9]{7,15}$/;
const callStatuses = new Set([
  "initiated", "ringing", "in-progress", "completed", "busy", "no-answer", "failed", "canceled", "rejected",
]);

export function equalSecret(supplied, expected) {
  if (typeof supplied !== "string" || typeof expected !== "string" || expected.length === 0) return false;
  const left = Buffer.from(supplied);
  const right = Buffer.from(expected);
  return left.length === right.length && timingSafeEqual(left, right);
}

export function createKoreaAITelAdapter(config, fetcher = fetch) {
  if (!accountPattern.test(config.accountId ?? "") || !config.apiKey) {
    throw new Error("Korea AI Telecom requires an account ID and API key.");
  }
  const base = config.apiOrigin ?? "https://api.koreaaitel.com";
  const accountPath = `${base}/v1/accounts/${encodeURIComponent(config.accountId)}`;

  return {
    async send(command) {
      const voice = command?.kind === "call";
      const from = voice ? config.callFrom : config.smsFrom;
      if (!["sms", "call"].includes(command?.kind) || !phonePattern.test(command?.to ?? "")) {
        return { status: "rejected" };
      }
      if (!phonePattern.test(from ?? "") || (voice && !config.callFlowId)) {
        return { status: "rejected" };
      }
      if (!voice && (typeof command.body !== "string" || !command.body.trim() || command.body.length > 2000)) {
        return { status: "rejected" };
      }

      const body = voice ? { CallFlowId: config.callFlowId } : { Body: command.body };
      if (voice && config.publicOrigin) {
        body.StatusCallback = new URL("/connectors/koreaaitel/webhooks/calls", config.publicOrigin).href;
      }

      try {
        const response = await fetcher(`${accountPath}/${voice ? "calls" : "messages"}`, {
          method: "POST",
          headers: { Authorization: `Bearer ${config.apiKey}`, "Content-Type": "application/json" },
          body: JSON.stringify({ From: from, To: command.to, ...body }),
          redirect: "error",
          signal: AbortSignal.timeout(8000),
        });
        if ([400, 401, 403, 404, 422].includes(response.status)) return { status: "rejected" };
        if (!response.ok) return { status: "unknown" };
        const result = await response.json();
        const id = voice ? result.callId : result.messageId;
        if (typeof id !== "string" || !accountPattern.test(id)) return { status: "unknown" };

        return { status: "accepted", provider_id: id };
      } catch {
        // A network failure can happen after the provider accepts the request.
        return { status: "unknown" };
      }
    },

    event(kind, rawForm, signature, now = Date.now()) {
      if (!config.publicOrigin || !config.signingKey) return null;
      const parameters = new URLSearchParams(rawForm);
      const entries = [...parameters];
      if (new Set(parameters.keys()).size !== entries.length) return null;
      const pathname = `/connectors/koreaaitel/webhooks/${kind === "sms" ? "messages" : "calls"}`;
      const url = new URL(pathname, config.publicOrigin).href;
      parameters.sort();
      const signed = [...parameters].reduce((data, [key, value]) => data + key + value, url);
      const digest = createHmac("sha256", config.signingKey).update(signed).digest("base64");
      if (!equalSecret(signature, digest) || parameters.get("AccountId") !== config.accountId) return null;

      const time = Date.parse(parameters.get("Timestamp") ?? "");
      if (!Number.isFinite(time) || time < now - 900_000 || time > now + 60_000) return null;
      const id = parameters.get(kind === "sms" ? "MessageId" : "CallId");
      const status = parameters.get(kind === "sms" ? "Status" : "CallStatus");
      const direction = parameters.get("Direction");
      const from = parameters.get("From");
      const to = parameters.get("To");
      if (!accountPattern.test(id ?? "") || !["inbound", "outbound"].includes(direction) ||
          !from || !to || from.length > 100 || to.length > 100) return null;
      if (kind === "sms") {
        if (!["sms", "lms", "mms"].includes(parameters.get("Type"))) return null;
        if (direction === "inbound" ? status !== "received" : !["sent", "failed"].includes(status)) return null;
      } else if (!callStatuses.has(status)) {
        return null;
      }
      const occurredAt = new Date(time).toISOString();
      const eventId = createHash("sha256").update(JSON.stringify([kind, id, status, occurredAt])).digest("hex");
      const event = { event_id: eventId, kind, provider_id: id, status, direction, from, to, occurred_at: occurredAt };
      const text = parameters.get("Body");
      if (kind === "sms" && direction === "inbound" && text !== null) event.body = text.slice(0, 4000);
      return event;
    },
  };
}
