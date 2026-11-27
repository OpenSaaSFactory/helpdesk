export function createReplyEmail(request, onAvailabilityChange) {
  const area = document.querySelector("[data-reply-email]");
  const toggle = area.querySelector("[data-reply-toggle]");
  const panel = area.querySelector("[data-reply-panel]");
  const addressForm = area.querySelector("[data-reply-address]");
  const codeForm = area.querySelector("[data-reply-code]");
  const actions = area.querySelector("[data-reply-actions]");
  const summary = area.querySelector("[data-reply-summary]");
  const status = area.querySelector("[data-reply-status]");
  const controls = area.querySelectorAll("button, input");
  let current;

  function render() {
    area.hidden = !current?.state?.available;
    toggle.setAttribute("aria-expanded", String(Boolean(current?.expanded)));
    toggle.textContent = current?.state?.enabled ? "이메일 답변 알림 설정" : "이메일로 답변 알림 받기";
    panel.hidden = !current?.expanded;
    const enabled = current?.state?.enabled && !current.editing;
    actions.hidden = summary.hidden = !enabled;
    summary.textContent = enabled ? `${current.state.masked_email} 주소로 답변 알림을 받고 있어요.` : "";
    addressForm.hidden = Boolean(enabled || current?.challenge);
    codeForm.hidden = Boolean(enabled || !current?.challenge);
    status.textContent = current?.notice ?? "";
    for (const control of controls) control.disabled = Boolean(current?.busy);
  }

  function clear() {
    if (!current) return;
    current = undefined;
    addressForm.reset();
    codeForm.reset();
    render();
  }

  function sync({ id, token, signal }) {
    if (current?.id === id && current.token === token) {
      if (Date.now() - current.checkedAt >= 30000 && !current.busy) void refresh(current);
      return;
    }
    clear();
    current = { id, token, signal, path: `/api/v1/visitor/conversations/${id}/reply_notifications` };
    void refresh(current);
  }

  async function refresh(selected) {
    selected.checkedAt = Date.now();
    try {
      const state = await request(selected.path, { token: selected.token, signal: selected.signal });
      if (current !== selected || selected.busy) return;
      selected.state = state;
      render();
      onAvailabilityChange(state.available);
    } catch {
      // The chat remains usable while notification settings are unavailable.
    }
  }

  async function mutate(path, method, body, apply, failure) {
    const selected = current;
    if (!selected || selected.busy) return;
    selected.busy = true;
    selected.notice = "";
    render();
    let nextFocus;
    try {
      const result = await request(selected.path + path, { token: selected.token, signal: selected.signal, method, body });
      if (current === selected) nextFocus = apply(selected, result);
    } catch (error) {
      if (current === selected) {
        selected.notice = error.status === 429 ? "요청이 많아요. 잠시 후 다시 시도해주세요." : failure;
      }
    } finally {
      if (current === selected) {
        selected.busy = false;
        render();
        nextFocus?.focus();
      }
    }
  }

  toggle.addEventListener("click", () => {
    if (!current) return;
    current.expanded = !current.expanded;
    render();
  });
  addressForm.addEventListener("submit", event => {
    event.preventDefault();
    const email = addressForm.elements.email.value.trim();
    void mutate("/challenge", "POST", { email }, (selected, result) => {
      selected.challenge = result.challenge_id;
      selected.notice = "받은 이메일의 인증 코드를 입력해주세요.";
      return codeForm.elements.code;
    }, "인증 코드를 요청하지 못했어요. 다시 시도해주세요.");
  });
  codeForm.addEventListener("submit", event => {
    event.preventDefault();
    if (!current?.challenge) return;
    const code = codeForm.elements.code.value.trim();
    void mutate("/verify", "POST", { challenge_id: current.challenge, code }, (selected, state) => {
      selected.challenge = undefined;
      selected.editing = false;
      selected.state = state;
      selected.notice = "이 상담의 답변 알림을 켰어요.";
      codeForm.reset();
      addressForm.reset();
      return toggle;
    }, "코드가 맞는지 확인해주세요. 만료되었다면 새 코드를 받아주세요.");
  });
  function changeAddress() {
    if (!current) return;
    current.editing = true;
    current.challenge = undefined;
    current.notice = "";
    codeForm.reset();
    render();
    addressForm.elements.email.focus();
  }
  area.querySelector("[data-reply-change]").addEventListener("click", changeAddress);
  area.querySelector("[data-reply-replace]").addEventListener("click", changeAddress);
  area.querySelector("[data-reply-disable]").addEventListener("click", () => {
    void mutate("", "DELETE", undefined, selected => {
      selected.state = { ...selected.state, enabled: false, masked_email: null };
      selected.notice = "이 상담의 답변 알림을 껐어요.";
      return toggle;
    }, "답변 알림을 끄지 못했어요. 다시 시도해주세요.");
  });

  return { sync, clear };
}
