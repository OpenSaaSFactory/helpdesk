import { createServer } from "node:http";
import { createKoreaAITelAdapter, equalSecret } from "./adapter.mjs";

const token = process.env.HELPDESK_CONNECTOR_TOKEN;
if (!token || token.length < 32) throw new Error("Set a connector token of at least 32 characters.");

const adapter = createKoreaAITelAdapter({
  accountId: process.env.KOREAAITEL_ACCOUNT_ID,
  apiKey: process.env.KOREAAITEL_API_KEY,
  apiOrigin: process.env.KOREAAITEL_API_ORIGIN,
  smsFrom: process.env.KOREAAITEL_SMS_FROM,
  callFrom: process.env.KOREAAITEL_CALL_FROM,
  callFlowId: process.env.KOREAAITEL_CALL_FLOW_ID,
  publicOrigin: process.env.KOREAAITEL_PUBLIC_ORIGIN,
  signingKey: process.env.KOREAAITEL_SIGNING_KEY,
});

async function readBody(request) {
  let bytes = 0;
  const chunks = [];
  for await (const chunk of request) {
    bytes += chunk.length;
    if (bytes > 32_768) throw new RangeError("The request is too large");
    chunks.push(chunk);
  }
  return Buffer.concat(chunks).toString("utf8");
}

function json(response, status, value) {
  response.writeHead(status, { "Content-Type": "application/json", "Cache-Control": "no-store" });
  response.end(JSON.stringify(value));
}

const server = createServer(async (request, response) => {
  if (request.method === "GET" && request.url === "/up") return response.writeHead(204).end();
  if (request.method !== "POST") return response.writeHead(404).end();

  try {
    if (request.url === "/v1/actions") {
      if (!equalSecret(request.headers.authorization, `Bearer ${token}`)) return response.writeHead(401).end();
      if (request.headers["content-type"]?.split(";")[0] !== "application/json") return response.writeHead(415).end();
      const command = JSON.parse(await readBody(request));
      return json(response, 200, await adapter.send(command));
    }

    const webhookPaths = {
      "/connectors/koreaaitel/webhooks/messages": "sms",
      "/connectors/koreaaitel/webhooks/calls": "call",
    };
    const kind = webhookPaths[request.url];
    if (!Object.hasOwn(webhookPaths, request.url)) return response.writeHead(404).end();
    if (request.headers["content-type"]?.split(";")[0] !== "application/x-www-form-urlencoded") {
      return response.writeHead(415).end();
    }
    const event = adapter.event(kind, await readBody(request), request.headers["x-signature"]);
    if (!event) return response.writeHead(403).end();
    const sink = process.env.CONNECTOR_EVENT_URL;
    if (!sink) return response.writeHead(503).end();
    const result = await fetch(sink, {
      method: "POST",
      headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
      body: JSON.stringify(event),
      redirect: "error",
      signal: AbortSignal.timeout(5000),
    });
    response.writeHead(result.ok ? 204 : 503).end();
  } catch (error) {
    const status = error instanceof SyntaxError ? 400 : error instanceof RangeError ? 413 : 503;
    response.writeHead(status).end();
  }
});

server.requestTimeout = 15_000;
server.listen(Number(process.env.PORT ?? 3000), "0.0.0.0");
