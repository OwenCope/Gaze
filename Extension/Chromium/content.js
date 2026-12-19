// Gaze Autofill, in the page.
//
// Puts a small Gaze button inside a login's password field (and its account field) and inside
// verification-code fields, only where Gaze has something saved for the site. Clicking it asks
// Gaze, which runs its face check in its own window; the page sees nothing until then, and
// then only the login the person picked. The button lives in a closed shadow root, out of the
// page's reach, and only a real click (not one a script makes) does anything.

(() => {
  if (window.__gazeAutofill) return;
  window.__gazeAutofill = true;

  let status = null;
  let statusPromise = null;
  let target = null;
  let kind = null;
  let host = null;
  let shadow = null;
  let button = null;
  let tip = null;
  let hideTimer = null;
  const filledByGaze = new WeakSet();

  const MARK = `<svg viewBox="0 0 24 24" width="100%" height="100%" aria-hidden="true">
    <g fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round">
      <path d="M4 8.5V6.5A2.5 2.5 0 0 1 6.5 4h2"/><path d="M15.5 4h2A2.5 2.5 0 0 1 20 6.5v2"/>
      <path d="M20 15.5v2a2.5 2.5 0 0 1-2.5 2.5h-2"/><path d="M8.5 20h-2A2.5 2.5 0 0 1 4 17.5v-2"/>
      <path d="M9 9.5v1.2"/><path d="M15 9.5v1.2"/><path d="M12 9.5v3.3l-1 .7"/><path d="M9.3 15.6c1.6 1.3 3.8 1.3 5.4 0"/>
    </g></svg>`;

  const STYLE = `
    :host { all: initial; }
    button {
      all: unset; box-sizing: border-box; display: grid; place-items: center; cursor: pointer;
      width: 24px; height: 24px; padding: 4px; border-radius: 50%;
      color: #1d1d1f; background: rgba(255, 255, 255, 0.72);
      -webkit-backdrop-filter: blur(12px) saturate(1.6); backdrop-filter: blur(12px) saturate(1.6);
      box-shadow: 0 0 0 0.5px rgba(0, 0, 0, 0.14), 0 2px 8px rgba(0, 0, 0, 0.14), inset 0 0.5px 0 rgba(255, 255, 255, 0.9);
      transition: transform 0.18s cubic-bezier(0.22, 1, 0.36, 1), opacity 0.18s;
    }
    button:hover { transform: scale(1.08); }
    button:active { transform: scale(0.94); }
    button:focus-visible { outline: 2px solid #0a84ff; outline-offset: 2px; }
    button.busy { animation: pulse 1.1s ease-in-out infinite; }
    @keyframes pulse { 50% { opacity: 0.55; } }
    .tip {
      position: absolute; top: 30px; right: 0; width: max-content; max-width: 240px;
      font: 12px/1.35 -apple-system, BlinkMacSystemFont, sans-serif; color: #1d1d1f;
      padding: 7px 10px; border-radius: 10px; background: rgba(255, 255, 255, 0.9);
      -webkit-backdrop-filter: blur(16px); backdrop-filter: blur(16px);
      box-shadow: 0 0 0 0.5px rgba(0, 0, 0, 0.12), 0 6px 18px rgba(0, 0, 0, 0.16);
    }
    .tip[hidden] { display: none; }
    @media (prefers-color-scheme: dark) {
      button { color: #f5f5f7; background: rgba(40, 40, 44, 0.72);
        box-shadow: 0 0 0 0.5px rgba(255, 255, 255, 0.18), 0 2px 8px rgba(0, 0, 0, 0.4), inset 0 0.5px 0 rgba(255, 255, 255, 0.18); }
      .tip { color: #f5f5f7; background: rgba(40, 40, 44, 0.92); }
    }`;

  function ask(operation, extra) {
    return new Promise((resolve) => {
      try {
        chrome.runtime.sendMessage(Object.assign({ operation }, extra || {}), (response) => {
          resolve(chrome.runtime.lastError || !response ? { ok: false } : response);
        });
      } catch (_) {
        resolve({ ok: false });
      }
    });
  }

  function currentStatus() {
    if (!statusPromise) statusPromise = ask("status").then((r) => (status = r));
    return statusPromise;
  }

  function usable(el) {
    return el instanceof HTMLInputElement && !el.disabled && !el.readOnly && el.getClientRects().length > 0;
  }

  function isPassword(el) {
    return usable(el) && el.type === "password";
  }

  function isCode(el) {
    if (!usable(el) || !["text", "tel", "number", ""].includes(el.type)) return false;
    if ((el.autocomplete || "").includes("one-time-code")) return true;
    const hint = [el.name, el.id, el.placeholder, el.getAttribute("aria-label")].join(" ").toLowerCase();
    return /\b(otp|one.?time|2fa|totp|mfa|verification|auth(entication)?.?code|security.?code)\b/.test(hint);
  }

  function isAccount(el) {
    if (!usable(el) || !["text", "email", "tel", ""].includes(el.type)) return false;
    const hint = [el.autocomplete, el.name, el.id, el.type].join(" ").toLowerCase();
    return /user|email|login|account|phone/.test(hint);
  }

  function passwordNear(el) {
    const scope = el.form || document;
    return Array.from(scope.querySelectorAll('input[type="password"]')).find(usable) || null;
  }

  function accountFor(password) {
    const scope = (password && password.form) || document;
    const inputs = Array.from(scope.querySelectorAll("input")).filter((i) => usable(i) && ["text", "email", "tel", ""].includes(i.type));
    const named = inputs.find((i) => /username|email/.test((i.autocomplete || "") + " " + i.type));
    if (named) return named;
    let before = null;
    for (const input of inputs) {
      if (password && input.compareDocumentPosition(password) & Node.DOCUMENT_POSITION_FOLLOWING) before = input;
    }
    return before;
  }

  function setValue(el, value) {
    const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value").set;
    el.focus();
    setter.call(el, value);
    el.dispatchEvent(new Event("input", { bubbles: true }));
    el.dispatchEvent(new Event("change", { bubbles: true }));
  }

  function build() {
    if (host) return;
    host = document.createElement("gaze-autofill");
    host.style.cssText = "all:initial;position:fixed;z-index:2147483647;top:0;left:0;display:none;";
    shadow = host.attachShadow({ mode: "closed" });
    shadow.innerHTML = `<style>${STYLE}</style><button type="button"></button><div class="tip" role="status" hidden></div>`;
    button = shadow.querySelector("button");
    tip = shadow.querySelector(".tip");
    button.innerHTML = MARK;
    // Keep the field focused while the button is pressed.
    button.addEventListener("mousedown", (event) => event.preventDefault());
    button.addEventListener("click", fill);
    host.addEventListener("mouseenter", () => clearTimeout(hideTimer));
    document.documentElement.appendChild(host);
  }

  function place() {
    if (!host || !target || !target.isConnected) return hide();
    const r = target.getBoundingClientRect();
    if (r.width < 70 || r.height < 18 || r.bottom < 0 || r.top > window.innerHeight) return hide();
    const size = Math.round(Math.min(26, Math.max(18, r.height - 10)));
    button.style.width = button.style.height = size + "px";
    host.style.left = Math.round(r.right - size - 7) + "px";
    host.style.top = Math.round(r.top + (r.height - size) / 2) + "px";
    host.style.display = "block";
  }

  function hide() {
    if (host) host.style.display = "none";
    if (tip) tip.hidden = true;
  }

  function say(text) {
    if (!tip) return;
    tip.textContent = text || "Nothing was filled.";
    tip.hidden = false;
    setTimeout(() => { if (tip) tip.hidden = true; }, 3500);
  }

  async function offer(field, what) {
    const s = status || (await currentStatus());
    if (!s || !s.ok) return;
    if (what === "code" ? !s.hasCode : !(s.count > 0)) return;
    target = field;
    kind = what;
    build();
    const label = what === "code" ? "Fill your code with Gaze" : "Fill your password with Gaze";
    button.setAttribute("aria-label", label);
    button.title = label;
    place();
  }

  async function fill(event) {
    if (!event.isTrusted || !target) return;
    const field = target;
    const what = kind;
    button.disabled = true;
    button.classList.add("busy");
    const response = await ask(what === "code" ? "code" : "fill");
    button.disabled = false;
    button.classList.remove("busy");
    if (!response || !response.ok) return say(response && response.error);
    if (what === "code") {
      if (response.code) setValue(field, response.code);
    } else if (typeof response.password === "string") {
      const password = isPassword(field) ? field : passwordNear(field);
      const account = isPassword(field) ? accountFor(field) : field;
      if (account && response.username) setValue(account, response.username);
      if (password) {
        setValue(password, response.password);
        filledByGaze.add(password);
      }
    }
    hide();
  }

  document.addEventListener("focusin", (event) => {
    const el = event.composedPath()[0];
    clearTimeout(hideTimer);
    if (isPassword(el) && (el.autocomplete || "") !== "new-password") offer(el, "password");
    else if (isCode(el)) offer(el, "code");
    else if (isAccount(el) && passwordNear(el)) offer(el, "password");
    else hide();
  }, true);

  document.addEventListener("focusout", () => {
    clearTimeout(hideTimer);
    hideTimer = setTimeout(hide, 250);
  }, true);

  window.addEventListener("scroll", place, true);
  window.addEventListener("resize", place);

  // A login the person typed themselves: Gaze asks, in its own window, whether to keep it.
  document.addEventListener("submit", async (event) => {
    if (!event.isTrusted) return;
    const form = event.target;
    const password = Array.from(form.querySelectorAll('input[type="password"]')).find((i) => i.value);
    if (!password || filledByGaze.has(password)) return;
    const s = status || (await currentStatus());
    if (!s || !s.ok) return;
    const account = accountFor(password);
    ask("save", { username: account ? account.value : "", password: password.value });
  }, true);
})();
