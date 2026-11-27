import { BadgeCheck, ChevronDown, ChevronRight, UserRound } from "lucide-react";
import { type ReactNode, useCallback, useEffect, useId, useRef, useState } from "react";
import { api, ApiError, type Conversation } from "./api";
import { useInboxResource } from "./use-inbox-resource";

type Customer = {
  id: string;
  name: string | null;
  email: string | null;
  phone: string | null;
  verified: boolean;
  external_member_id: string | null;
};

type CustomerConversation = Pick<Conversation, "id" | "status" | "created_at" | "updated_at"> & {
  inbox_name: string;
};

type CustomerHistory = {
  customer: Customer;
  conversations: CustomerConversation[];
  next_cursor: string | null;
};

type AdditionalHistory = {
  anchor: string;
  entries: CustomerConversation[];
  next: string | null;
};

const historyDate = new Intl.DateTimeFormat("ko-KR", { dateStyle: "medium", timeStyle: "short" });
const deliveryLabels = {
  pending: "대기", excluded: "발송 제외", accepted: "SMTP 접수", failed: "실패", unknown: "결과 불명",
};
type Delivery = { status: keyof typeof deliveryLabels | null; masked_email: string | null };

export function CustomerPanel({ conversationId, path, token, revision, expire, openConversation, tagEditor }: {
  conversationId: string;
  path: string;
  token: string;
  revision: number;
  expire: () => void;
  openConversation: (id: string) => void;
  tagEditor?: ReactNode;
}) {
  const contentId = useId();
  const [expanded, setExpanded] = useState(false);
  const load = useCallback(async (signal: AbortSignal) =>
    api<CustomerHistory>(path + "/customer?limit=20", { token, signal }),
  [path, token]);
  const history = useInboxResource(conversationId, revision, load, expire);
  const loadDelivery = useCallback((signal: AbortSignal) =>
    api<Delivery>(path + "/customer_reply_delivery", { token, signal }), [path, token]);
  const delivery = useInboxResource(conversationId, revision, loadDelivery, expire).value;
  const [additional, setAdditional] = useState<AdditionalHistory>();
  const [moreError, setMoreError] = useState("");
  const [loadingMore, setLoadingMore] = useState(false);
  const moreRequest = useRef<AbortController | null>(null);
  const anchor = history.value?.next_cursor;
  const page = additional?.anchor === anchor ? additional : undefined;
  const next = page ? page.next : anchor;
  const entries = history.value?.conversations ?? [];
  const allEntries = page
    ? [...new Map([...page.entries, ...entries].map((entry) => [entry.id, entry])).values()]
      .sort((first, second) => second.updated_at.localeCompare(first.updated_at) || second.id.localeCompare(first.id))
    : entries;

  useEffect(() => () => moreRequest.current?.abort(), []);

  async function loadMore() {
    if (!anchor || !next || moreRequest.current) return;

    const controller = new AbortController();
    moreRequest.current = controller;
    setLoadingMore(true);
    setMoreError("");
    try {
      const query = new URLSearchParams({ limit: "20", after: next });
      const result = await api<CustomerHistory>(path + "/customer?" + query, { token, signal: controller.signal });
      if (controller.signal.aborted) return;
      setAdditional({
        anchor,
        entries: [...(page?.entries ?? []), ...result.conversations],
        next: result.next_cursor,
      });
    } catch (error) {
      if (controller.signal.aborted) return;
      if (error instanceof ApiError && error.status === 401) expire();
      else setMoreError("이전 상담을 더 불러오지 못했습니다.");
    } finally {
      if (!controller.signal.aborted) {
        moreRequest.current = null;
        setLoadingMore(false);
      }
    }
  }

  const customer = history.value?.customer;
  return (
    <aside className={`customer-panel ${expanded ? "customer-panel-expanded" : ""}`} aria-label="고객 정보와 상담 관리">
      <button className="customer-panel-toggle secondary-button" type="button" aria-controls={contentId}
        aria-expanded={expanded} onClick={() => setExpanded(!expanded)} data-testid="customer-panel-toggle">
        <UserRound size={16} aria-hidden="true" /> 고객 정보와 상담 관리
        <ChevronDown size={15} aria-hidden="true" />
      </button>
      <div id={contentId} className="customer-panel-content">
        {tagEditor}
        <section className="customer-card" aria-label="고객 정보" data-testid="customer-profile">
          <h3>고객 정보</h3>
          {history.loading && <p className="field-hint" role="status">고객 정보를 불러오는 중입니다.</p>}
          {history.failed && <p className="field-hint" role="status">고객 정보를 불러오지 못했습니다.</p>}
          {customer && (
            <>
              <strong>{customer.name || customer.external_member_id || "익명 방문자"}</strong>
              {customer.verified && (
                <p className="customer-verification verified"><BadgeCheck size={15} aria-hidden="true" /> 확인된 회원</p>
              )}
              {(customer.external_member_id || customer.email || customer.phone) && (
                <dl>
                  {customer.external_member_id && <><dt>회원 ID</dt><dd>{customer.external_member_id}</dd></>}
                  {customer.email && <><dt>이메일</dt><dd>{customer.email}</dd></>}
                  {customer.phone && <><dt>전화번호</dt><dd>{customer.phone}</dd></>}
                </dl>
              )}
            </>
          )}
          {delivery && (delivery.status || delivery.masked_email) && (
            <dl className="customer-reply-delivery" data-testid="customer-reply-delivery">
              <dt>답변 이메일</dt><dd>{delivery.status ? deliveryLabels[delivery.status] : "수신 신청됨"}</dd>
              {delivery.masked_email && <><dt>수신 주소</dt><dd>{delivery.masked_email}</dd></>}
            </dl>
          )}
        </section>
        {history.value && (
          <section className="customer-card" aria-label="상담 이력" data-testid="customer-history">
            <h3>상담 이력</h3>
            {allEntries.length === 0 && <p className="field-hint">상담 이력이 없습니다.</p>}
            <ul className="customer-history-list">
              {allEntries.map((entry) => {
                const selected = entry.id === conversationId;
                return (
                  <li key={entry.id}>
                    <button type="button" aria-current={selected ? "true" : undefined}
                      data-testid={`customer-history-${entry.id}`} onClick={() => {
                        if (!selected) openConversation(entry.id);
                      }}>
                      <span>
                        <strong>{entry.inbox_name}</strong>
                        <span>{entry.status === "resolved" ? "종료" : "진행 중"}</span>
                        <time dateTime={entry.updated_at}>{historyDate.format(new Date(entry.updated_at))}</time>
                      </span>
                      {!selected && <ChevronRight size={14} aria-hidden="true" />}
                    </button>
                  </li>
                );
              })}
            </ul>
            {moreError && <p className="field-hint" role="alert">{moreError}</p>}
            {next && (
              <button className="secondary-button customer-history-more" type="button" disabled={loadingMore}
                onClick={() => void loadMore()} data-testid="customer-history-more">
                {loadingMore ? "불러오는 중" : "더 보기"}
              </button>
            )}
          </section>
        )}
      </div>
    </aside>
  );
}
