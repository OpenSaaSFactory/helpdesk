import { Mail } from "lucide-react";
import { type FormEvent, useState } from "react";
import { api, ApiError } from "./api";

export type CustomerReplySettingsValue = {
  configured: boolean;
  enabled: boolean;
  return_url: string | null;
};

export function CustomerReplySettings({ inboxId, base, settings, token, memberInbox, expire, reload }: {
  inboxId: string;
  base: string;
  settings: CustomerReplySettingsValue;
  token: string;
  memberInbox: boolean;
  expire: () => void;
  reload: () => void;
}) {
  const [enabled, setEnabled] = useState(settings.enabled);
  const [pending, setPending] = useState(false);
  const [notice, setNotice] = useState("");
  const [error, setError] = useState("");

  async function save(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (pending) return;

    const form = new FormData(event.currentTarget);
    const returnUrl = String(form.get("return_url") ?? "").trim();
    setError("");
    setNotice("");
    setPending(true);
    try {
      await api(`${base}/inboxes/${encodeURIComponent(inboxId)}/customer_reply_notifications`, {
        token, method: "PATCH", body: { enabled, return_url: returnUrl || null },
      });
      setNotice("저장했습니다.");
      reload();
    } catch (failure) {
      if (failure instanceof ApiError && failure.status === 401) expire();
      else if (failure instanceof ApiError && failure.status === 422) setError("지원 페이지 주소와 메일 전송 설정을 확인해 주세요.");
      else setError("답변 알림 설정을 저장하지 못했습니다.");
    } finally {
      setPending(false);
    }
  }

  return (
    <form className="customer-reply-settings" onSubmit={save}>
      <h4><Mail size={16} aria-hidden="true" /> 고객 답변 이메일</h4>
      {!settings.configured && <p className="field-hint">서버에서 SMTP와 고객 알림 주소를 설정하면 사용할 수 있습니다.</p>}
      <label className="reply-setting-toggle">
        <input type="checkbox" checked={enabled} disabled={pending || (!settings.configured && !enabled)}
          onChange={event => setEnabled(event.target.checked)} data-testid={`reply-setting-enabled-${inboxId}`} />
        이 상담함에서 답변 이메일 받기 제공
      </label>
      <label htmlFor={`reply-setting-url-${inboxId}`}>고객 사이트 지원 페이지</label>
      <input type="url" name="return_url" id={`reply-setting-url-${inboxId}`} maxLength={2048}
        placeholder="https://example.com/support" defaultValue={settings.return_url ?? ""} required={enabled && memberInbox}
        disabled={pending} aria-describedby={`reply-setting-hint-${inboxId}`} />
      <p className="field-hint" id={`reply-setting-hint-${inboxId}`}>회원이 이메일에서 돌아올 위젯 설치 페이지입니다.</p>
      {error && <p className="form-error" role="alert">{error}</p>}
      <div className="reply-setting-actions">
        <button type="submit" className="secondary-button" disabled={pending}
          data-testid={`reply-setting-save-${inboxId}`}>{pending ? "저장 중" : "답변 알림 설정 저장"}</button>
        <span className="field-hint" role="status">{notice}</span>
      </div>
    </form>
  );
}
