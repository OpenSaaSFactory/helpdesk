const mib = 1024 * 1024;
const supported = /\.(?:jpe?g|png|webp|pdf)$/i;

function labelSize(bytes) {
  return bytes >= mib ? `${(bytes / mib).toFixed(1)} MiB` : `${Math.ceil(bytes / 1024)} KiB`;
}

function element(tag, text, className) {
  const node = document.createElement(tag);
  if (text) node.textContent = text;
  if (className) node.className = className;
  return node;
}

function action(text, callback) {
  const button = element("button", text, "attachment-action");
  button.type = "button";
  button.addEventListener("click", callback);
  return button;
}

export function createAttachmentDraft({ root, newId, uploadContext, onChange }) {
  const input = root.querySelector("input[type=file]");
  const queue = root.querySelector("[data-attachment-queue]");
  const error = root.querySelector("[data-attachment-error]");
  let items = [];
  let disabled = true;

  function showError(messages) {
    error.hidden = !messages.length;
    error.textContent = messages.join(" ");
  }

  function render() {
    queue.hidden = !items.length;
    queue.replaceChildren(...items.map(item => {
      const row = element("li");
      const status = element("span", item.error || (item.value ? "첨부 준비 완료" : "올리는 중"));
      status.setAttribute("role", "status");
      row.append(element("strong", item.file.name), element("span", labelSize(item.file.size)), status);
      if (item.error) row.append(action("다시 올리기", () => void upload(item)));
      const remove = action("빼기", () => {
        item.request?.abort();
        items = items.filter(entry => entry !== item);
        update();
      });
      remove.setAttribute("aria-label", `${item.file.name} 빼기`);
      row.append(remove);
      for (const button of row.querySelectorAll("button")) button.disabled = disabled;
      return row;
    }));
  }

  function update() {
    render();
    onChange();
  }

  async function upload(item) {
    const controller = new AbortController();
    item.request = controller;
    item.error = undefined;
    update();
    try {
      const { token, conversationId } = await uploadContext();
      controller.signal.throwIfAborted();
      const data = new FormData();
      data.set("file", item.file);
      data.set("audience", "visitor");
      data.set("client_upload_id", item.id);
      if (conversationId) data.set("conversation_id", conversationId);
      const response = await fetch("/api/v1/attachments/uploads", {
        method: "POST", headers: { Authorization: `Bearer ${token}` }, body: data, signal: controller.signal,
      });
      const result = await response.json().catch(() => undefined);
      if (!response.ok) throw new Error(result?.error?.message || "파일을 올리지 못했어요.");
      controller.signal.throwIfAborted();
      item.value = result.attachment;
    } catch (failure) {
      if (!controller.signal.aborted) item.error = failure.message || "파일을 올리지 못했어요.";
    } finally {
      if (item.request === controller) item.request = undefined;
      if (items.includes(item)) update();
    }
  }

  input.addEventListener("change", () => {
    const messages = [];
    const selected = [];
    let total = items.reduce((sum, item) => sum + item.file.size, 0);
    for (const file of input.files) {
      if (!supported.test(file.name) || file.size < 1 || file.size > 10 * mib) {
        messages.push(`${file.name}: 지원 형식과 10 MiB 한도를 확인해 주세요.`);
      } else if (items.length >= 5 || total + file.size > 25 * mib) {
        messages.push(`${file.name}: 메시지당 5개, 합계 25 MiB까지 보낼 수 있어요.`);
      } else {
        const item = { id: newId(), file };
        items.push(item);
        selected.push(item);
        total += file.size;
      }
    }
    input.value = "";
    showError(messages);
    selected.forEach(item => void upload(item));
  });

  return {
    ids: () => items.flatMap(item => item.value ? [item.value.id] : []),
    blocked: () => items.some(item => !item.value),
    disable(value) {
      if (value === disabled) return;
      disabled = value;
      input.disabled = value;
      for (const button of queue.querySelectorAll("button")) button.disabled = value;
    },
    reset() {
      for (const item of items) item.request?.abort();
      items = [];
      showError([]);
      render();
    },
    expire() {
      for (const item of items) {
        item.request?.abort();
        item.value = undefined;
        item.error = "상담 연결을 확인한 뒤 다시 올려 주세요.";
      }
      render();
    },
  };
}

export function createAttachmentHistory(tokenFor) {
  const views = new Set();

  async function getBlob(file, signal, preview = false) {
    const token = tokenFor();
    if (!token) throw new Error("Session required");
    const response = await fetch(`/api/v1/attachments/${encodeURIComponent(file.id)}${preview ? "?preview=1" : ""}`, {
      headers: { Authorization: `Bearer ${token}` }, cache: "no-store", signal,
    });
    if (!response.ok) throw new Error("Attachment unavailable");
    return response.blob();
  }

  function renderFile(file) {
    const item = element("li");
    const state = { controller: new AbortController() };
    const { signal } = state.controller;
    views.add(state);
    const download = action(`${file.filename} 내려받기`, async () => {
      download.disabled = true;
      error.hidden = true;
      try {
        const blob = await getBlob(file, signal);
        signal.throwIfAborted();
        const link = document.createElement("a");
        link.href = URL.createObjectURL(blob);
        link.download = file.filename;
        document.body.append(link);
        link.click();
        link.remove();
        setTimeout(() => URL.revokeObjectURL(link.href), 1000);
      } catch {
        if (!signal.aborted) error.hidden = false;
      } finally {
        download.disabled = false;
      }
    });
    const error = element("p", "파일을 내려받지 못했어요.", "attachment-hint");
    error.hidden = true;
    error.setAttribute("role", "alert");
    item.append(download, element("span", labelSize(file.byte_size), "attachment-hint"), error);

    if (file.preview) {
      state.observer = new IntersectionObserver(entries => {
        if (!entries.some(entry => entry.isIntersecting)) return;
        state.observer.disconnect();
        void getBlob(file, signal, true).then(blob => {
          if (signal.aborted) return;
          const image = document.createElement("img");
          state.url = URL.createObjectURL(blob);
          image.alt = `${file.filename} 미리보기`;
          image.src = state.url;
          item.prepend(image);
        }).catch(() => {});
      });
      state.observer.observe(item);
    }
    return item;
  }

  return {
    render(files) {
      const list = element("ul", "", "message-files");
      list.setAttribute("aria-label", "첨부파일");
      list.append(...files.map(renderFile));
      return list;
    },
    reset() {
      for (const state of views) {
        state.observer?.disconnect();
        state.controller.abort();
        if (state.url) URL.revokeObjectURL(state.url);
      }
      views.clear();
    },
  };
}
