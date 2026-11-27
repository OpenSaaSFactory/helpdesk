import { createHmac } from "node:crypto";
import { test } from "node:test";
import assert from "node:assert/strict";
import { createKoreaAITelAdapter } from "./adapter.mjs";

const config = {
  accountId: "example",
  apiKey: "test-key",
  apiOrigin: "https://provider.example.test",
  smsFrom: "07012345678",
  callFrom: "07087654321",
  callFlowId: "example-flow",
  publicOrigin: "https://helpdesk.example.test",
  signingKey: "test-signing-key",
};

test("maps SMS and call commands to the Korea AI Telecom account API", async () => {
  const requests = [];
  const adapter = createKoreaAITelAdapter(config, async (url, options) => {
    requests.push([url, options.headers.Authorization, JSON.parse(options.body)]);
    return Response.json({ messageId: "MGexample", callId: "CAexample" }, { status: 201 });
  });

  assert.deepEqual(await adapter.send({ kind: "sms", to: "01012345678", body: "Hello" }), {
    status: "accepted", provider_id: "MGexample",
  });
  assert.deepEqual(await adapter.send({ kind: "call", to: "01012345678" }), {
    status: "accepted", provider_id: "CAexample",
  });
  assert.deepEqual(requests, [
    ["https://provider.example.test/v1/accounts/example/messages", "Bearer test-key", {
      From: config.smsFrom, To: "01012345678", Body: "Hello",
    }],
    ["https://provider.example.test/v1/accounts/example/calls", "Bearer test-key", {
      From: config.callFrom, To: "01012345678", CallFlowId: config.callFlowId,
      StatusCallback: "https://helpdesk.example.test/connectors/koreaaitel/webhooks/calls",
    }],
  ]);
});

test("ambiguous upstream failures return unknown without retry", async () => {
  let calls = 0;
  const adapter = createKoreaAITelAdapter(config, async () => {
    calls += 1;
    throw new Error("Network connection broke");
  });
  assert.deepEqual(await adapter.send({ kind: "sms", to: "01012345678", body: "Hello" }), { status: "unknown" });
  assert.equal(calls, 1);
});

test("verifies and normalizes signed message and call events", () => {
  const now = Date.parse("2026-11-27T03:00:00.000Z");
  const adapter = createKoreaAITelAdapter(config);
  const fields = {
    AccountId: config.accountId, Timestamp: new Date(now).toISOString(),
    Direction: "inbound", From: "+821012345678", To: "+827012345678",
  };
  const form = new URLSearchParams({ ...fields, MessageId: "MGexample", Type: "sms", Status: "received", Body: "안녕하세요" });
  const callForm = new URLSearchParams({ ...fields, CallId: "CAexample", CallStatus: "completed" });
  const signature = (path, values) => createHmac("sha256", config.signingKey).update(config.publicOrigin + path +
    [...values].sort(([left], [right]) => left < right ? -1 : left > right ? 1 : 0)
      .map(([key, value]) => key + value).join("")).digest("base64");
  const smsSignature = signature("/connectors/koreaaitel/webhooks/messages", form);
  const callSignature = signature("/connectors/koreaaitel/webhooks/calls", callForm);
  const first = adapter.event("sms", form.toString(), smsSignature, now);
  assert.equal(first.body, "안녕하세요");
  assert.equal(first.from, "+821012345678");
  assert.equal(first.event_id, adapter.event("sms", form.toString(), smsSignature, now).event_id);
  assert.equal(adapter.event("call", callForm.toString(), callSignature, now).status, "completed");
  assert.equal(adapter.event("sms", form.toString(), smsSignature, now + 901_000), null);
  assert.equal(adapter.event("sms", form.toString().replace("received", "sent"), smsSignature, now), null);
});
