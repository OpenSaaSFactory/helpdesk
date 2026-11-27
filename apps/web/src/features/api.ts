export type Session = {
  token: string;
  expires_at: string;
};

export type Workspace = {
  id: string;
  name: string;
  role: string;
};

export type Member = {
  id: string;
  email: string;
  role: string;
};

export type ConversationTag = { id: string; name: string; archived: boolean };

export type Conversation = {
  id: string;
  inbox_id: string;
  status: "open" | "resolved";
  assignee_id: string | null;
  team_id?: string | null;
  snoozed_until?: string | null;
  routing_timezone?: string;
  created_at: string;
  updated_at: string;
  last_message_at?: string | null;
  last_message_preview?: string | null;
  last_customer_message_at?: string | null;
  last_read_message_id?: string | null;
  unread_count?: number;
  channel?: string;
  customer_name?: string | null;
  tags?: ConversationTag[];
  search_match?: { message_id: string; excerpt: string };
};

export type MessageAttachment = { id: string; filename: string; content_type: string; byte_size: number; preview: boolean };

export type Message = {
  id: string;
  conversation_id: string;
  client_message_id: string;
  sender_type: "visitor" | "agent";
  body: string;
  created_at: string;
  position?: number;
  attachments?: MessageAttachment[];
};

type TimelineActor = { user_id: string; name: string };

export type NoteMention = { user_id: string; start: number; end: number };

export type TimelineEntry = { id: string; created_at: string } & (
  | { kind: "message"; message: Message; author?: TimelineActor | null }
  | { kind: "internal_note"; body: string; author: TimelineActor; mentions: (NoteMention & TimelineActor)[] }
  | { kind: "assignment_changed"; actor: TimelineActor | { user_id: null; name: string }; previous_assignee: TimelineActor | null; assignee: TimelineActor | null }
);

export type TimelinePage = {
  entries: TimelineEntry[];
  previous_cursor: string | null;
  next_cursor: string | null;
};

export class ApiError extends Error {
  constructor(public readonly status: number) {
    super(`HTTP ${status}`);
  }
}

export async function api<T>(
  path: string,
  options: { token?: string; method?: string; body?: unknown; signal?: AbortSignal; keepalive?: boolean } = {},
): Promise<T> {
  const { token, method = "GET", body, signal } = options;
  const headers = new Headers({ Accept: "application/json" });
  if (token) headers.set("Authorization", `Bearer ${token}`);
  if (body !== undefined) headers.set("Content-Type", "application/json");

  const response = await fetch(`/api/v1${path}`, {
    method,
    headers,
    body: body === undefined ? undefined : JSON.stringify(body),
    signal,
    keepalive: options.keepalive,
    cache: "no-store",
  });
  if (!response.ok) throw new ApiError(response.status);
  if (response.status === 204) return undefined as T;
  if (response.status === 202) {
    const value = await response.text();
    return value ? JSON.parse(value) as T : undefined as T;
  }
  return response.json() as Promise<T>;
}

export async function collection<Key extends "conversations" | "messages" | "actions" | "events", Item>(
  path: string,
  key: Key,
  token: string,
  signal: AbortSignal,
  options: Record<string, string> = {},
): Promise<Item[]> {
  const records: Item[] = [];
  let cursor: string | undefined;
  do {
    const query = new URLSearchParams({ limit: "100", ...options });
    if (cursor) query.set("after", cursor);
    const page: Record<Key, Item[]> & { next_cursor: string | null } = await api(
      `${path}?${query}`,
      { token, signal },
    );
    records.push(...page[key]);
    cursor = page.next_cursor ?? undefined;
  } while (cursor);
  return records;
}

export function conversationPath(workspaceId: string, conversationId?: string) {
  const list = `/workspaces/${encodeURIComponent(workspaceId)}/conversations`;
  return conversationId ? `${list}/${encodeURIComponent(conversationId)}` : list;
}

export function newMessageId() {
  const bytes = crypto.getRandomValues(new Uint8Array(16));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  const hex = Array.from(bytes, (byte) => byte.toString(16).padStart(2, "0")).join("");
  return [hex.slice(0, 8), hex.slice(8, 12), hex.slice(12, 16), hex.slice(16, 20), hex.slice(20)].join("-");
}
