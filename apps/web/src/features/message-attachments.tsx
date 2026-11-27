import { Download, Paperclip } from "lucide-react";
import { useEffect, useRef, useState } from "react";
import { newMessageId, type MessageAttachment } from "./api";
import styles from "./message-attachments.module.css";

const accept = ".jpg,.jpeg,.png,.webp,.pdf";
const supported = /\.(?:jpe?g|png|webp|pdf)$/i;
const mib = 1024 * 1024;

type Options = { token: string; audience: "agent" | "return"; workspaceId?: string; conversationId: string };
type Draft = { clientId: string; file: File; attachment?: MessageAttachment; error?: string };

function size(bytes: number) {
  return bytes >= mib ? `${(bytes / mib).toFixed(1)} MiB` : `${Math.ceil(bytes / 1024)} KiB`;
}

export function useAttachmentDraft({ token, audience, workspaceId, conversationId }: Options) {
  const [items, setItems] = useState<Draft[]>([]);
  const [error, setError] = useState("");
  const current = useRef<Draft[]>([]);
  const requests = useRef(new Map<string, AbortController>());

  function update(change: (draft: Draft[]) => Draft[]) {
    current.current = change(current.current);
    setItems(current.current);
  }

  useEffect(() => {
    const active = requests.current;
    return () => {
      active.forEach(controller => controller.abort());
      active.clear();
    };
  }, [token, workspaceId, conversationId]);

  async function upload(item: Draft) {
    const controller = new AbortController();
    requests.current.set(item.clientId, controller);
    const data = new FormData();
    data.set("file", item.file);
    data.set("audience", audience);
    data.set("client_upload_id", item.clientId);
    data.set("conversation_id", conversationId);
    if (workspaceId) data.set("workspace_id", workspaceId);

    update(draft => draft.map(entry => entry.clientId === item.clientId ? { ...entry, error: undefined } : entry));
    try {
      const response = await fetch("/api/v1/attachments/uploads", {
        method: "POST", headers: { Authorization: `Bearer ${token}` }, body: data, signal: controller.signal,
      });
      const result = await response.json().catch(() => undefined);
      if (!response.ok) throw new Error(result?.error?.message ?? "파일을 올리지 못했습니다.");
      if (!controller.signal.aborted) {
        update(draft => draft.map(entry => entry.clientId === item.clientId ? { ...entry, attachment: result.attachment } : entry));
      }
    } catch (failure) {
      if (!controller.signal.aborted) {
        const message = failure instanceof Error ? failure.message : "파일을 올리지 못했습니다.";
        update(draft => draft.map(entry => entry.clientId === item.clientId ? { ...entry, error: message } : entry));
      }
    } finally {
      if (requests.current.get(item.clientId) === controller) requests.current.delete(item.clientId);
    }
  }

  function choose(files: FileList) {
    const accepted: Draft[] = [];
    let total = current.current.reduce((sum, draft) => sum + draft.file.size, 0);
    const errors: string[] = [];
    for (const file of files) {
      if (!supported.test(file.name) || file.size < 1 || file.size > 10 * mib) {
        errors.push(`${file.name}: 지원 형식과 10 MiB 한도를 확인해 주세요.`);
      } else if (current.current.length + accepted.length >= 5 || total + file.size > 25 * mib) {
        errors.push(`${file.name}: 메시지당 5개, 합계 25 MiB까지 보낼 수 있습니다.`);
      } else {
        accepted.push({ file, clientId: newMessageId() });
        total += file.size;
      }
    }
    setError(errors.join(" "));
    update(draft => [...draft, ...accepted]);
    accepted.forEach(item => void upload(item));
  }

  function remove(clientId: string) {
    requests.current.get(clientId)?.abort();
    requests.current.delete(clientId);
    update(draft => draft.filter(entry => entry.clientId !== clientId));
  }

  function clear() {
    requests.current.forEach(controller => controller.abort());
    requests.current.clear();
    update(() => []);
    setError("");
  }

  return { items, error, choose, remove, retry: upload, clear,
    blocked: items.some(item => !item.attachment), ids: items.flatMap(item => item.attachment ? [item.attachment.id] : []) };
}

export function AttachmentDraftFields({ draft, disabled }: { draft: ReturnType<typeof useAttachmentDraft>; disabled: boolean }) {
  return <div className={styles.draft}>
    <label className={`${styles.pick} secondary-button`}>
      <Paperclip size={15} aria-hidden="true" /> 파일 첨부
      <input type="file" accept={accept} multiple aria-label="파일 첨부" disabled={disabled}
        onChange={event => {
          if (event.currentTarget.files) draft.choose(event.currentTarget.files);
          event.currentTarget.value = "";
        }} />
    </label>
    <p className={styles.hint}>JPEG, PNG, WebP, PDF · 최대 5개 · 파일당 10 MiB · 합계 25 MiB</p>
    {draft.error && <p className="form-error" role="alert">{draft.error}</p>}
    {draft.items.length > 0 && (
      <ul className={styles.items} aria-label="전송할 파일">
        {draft.items.map(item => <li key={item.clientId} className={styles.item}>
          <strong>{item.file.name}</strong><span>{size(item.file.size)}</span>
          <span role="status">{item.error ? item.error : item.attachment ? "첨부 준비 완료" : "올리는 중"}</span>
          {item.error && <button type="button" className="secondary-button" disabled={disabled}
            onClick={() => void draft.retry(item)}>다시 올리기</button>}
          <button type="button" className="secondary-button" disabled={disabled}
            aria-label={`${item.file.name} 빼기`} onClick={() => draft.remove(item.clientId)}>빼기</button>
        </li>)}
      </ul>
    )}
  </div>;
}

async function getFile(id: string, token: string, signal: AbortSignal, preview = false) {
  const response = await fetch(`/api/v1/attachments/${encodeURIComponent(id)}${preview ? "?preview=1" : ""}`, {
    headers: { Authorization: `Bearer ${token}` }, cache: "no-store", signal,
  });
  if (!response.ok) throw new Error("Attachment unavailable");
  return response.blob();
}

function AttachmentItem({ attachment, token }: { attachment: MessageAttachment; token: string }) {
  const area = useRef<HTMLLIElement>(null);
  const downloadRequest = useRef<AbortController | null>(null);
  const [preview, setPreview] = useState("");
  const [failed, setFailed] = useState(false);
  const [pending, setPending] = useState(false);

  useEffect(() => {
    const controller = new AbortController();
    let url = "";
    const observer = new IntersectionObserver(entries => {
      if (!entries.some(entry => entry.isIntersecting)) return;
      observer.disconnect();
      void getFile(attachment.id, token, controller.signal, true).then(blob => {
        if (controller.signal.aborted) return;
        url = URL.createObjectURL(blob);
        setPreview(url);
      }).catch(() => {});
    });
    if (attachment.preview && area.current) observer.observe(area.current);
    const active = downloadRequest;
    return () => {
      observer.disconnect();
      controller.abort();
      active.current?.abort();
      if (url) URL.revokeObjectURL(url);
    };
  }, [attachment.id, attachment.preview, token]);

  async function download() {
    if (downloadRequest.current) return;
    const controller = new AbortController();
    downloadRequest.current = controller;
    setPending(true);
    setFailed(false);
    try {
      const blob = await getFile(attachment.id, token, controller.signal);
      if (controller.signal.aborted) return;
      const link = document.createElement("a");
      link.href = URL.createObjectURL(blob);
      link.download = attachment.filename;
      document.body.append(link);
      link.click();
      link.remove();
      window.setTimeout(() => URL.revokeObjectURL(link.href), 1000);
    } catch {
      if (!controller.signal.aborted) setFailed(true);
    } finally {
      downloadRequest.current = null;
      if (!controller.signal.aborted) setPending(false);
    }
  }

  return <li className={styles.file} ref={area}>
    {preview && <img className={styles.preview} src={preview} alt={`${attachment.filename} 미리보기`} />}
    <button className={`${styles.download} secondary-button`} type="button" disabled={pending} onClick={() => void download()}>
      <Download size={14} aria-hidden="true" /> {attachment.filename} 내려받기
    </button>
    <span>{size(attachment.byte_size)}</span>
    {failed && <p className="form-error" role="alert">파일을 내려받지 못했습니다.</p>}
  </li>;
}

export function MessageAttachments({ files, token }: { files?: MessageAttachment[]; token: string }) {
  return files?.length ? <ul className={styles.list} aria-label="첨부파일">
    {files.map(file => <AttachmentItem key={file.id} attachment={file} token={token} />)}
  </ul> : null;
}
