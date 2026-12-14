(() => {
  "use strict";

  if (window.__shieldPadPageGuardInstalled) return;
  window.__shieldPadPageGuardInstalled = true;

  const state = {
    enabled: true,
    blockPopups: true,
    lastUserGestureAt: 0,
    lastUserGestureTarget: null,
    lastAllowedPopupAt: 0,
    dialogTimestamps: []
  };

  // Known popup, popunder, malvertising, and ad-redirect domains.
  const AD_POPUP_DOMAIN_RE = /(?:^|\.)(?:popads\.net|popcash\.net|propellerads\.com|propellerclick\.com|propellerpops\.com|adsterra\.com|highperformanceformat\.com|topcreativeformat\.com|profitabledisplaynetwork\.com|profitablegatecpm\.com|effectivegatecpm\.com|exoclick\.com|exosrv\.com|realsrv\.com|juicyads\.com|trafficjunky\.net|trafficstars\.com|hilltopads\.(?:net|com)|clickadu\.com|admaven\.com|ad-maven\.com|monetag\.com|onclicka\.com|onclickperformance\.com|onclickmax\.com|galaksion\.com|zeropark\.com|pushground\.com|evadav\.com|richpush\.co|bidvertiser\.com|adcash\.com|acscdn\.com|popmyads\.com|popunder\.net|plugrush\.com|clickadilla\.com|twinred\.com|tsyndicate\.com|doubleclick\.net|googlesyndication\.com|taboola\.com|outbrain\.com|mgid\.com|revcontent\.com|adf\.ly|shorte\.st|ouo\.io)$/i;

  // Trusted OAuth / checkout / identity providers allowed on explicit user tap.
  const TRUSTED_POPUP_HOST_RE = /(?:^|\.)(?:accounts\.google\.com|appleid\.apple\.com|login\.microsoftonline\.com|login\.live\.com|github\.com|gitlab\.com|auth0\.com|okta\.com|paypal\.com|checkout\.stripe\.com|stripe\.com|facebook\.com|twitter\.com|x\.com|discord\.com)$/i;

  function notifyBlocked(kind, target) {
    try {
      window.dispatchEvent(
        new CustomEvent("shieldpad:blocked", {
          detail: { kind, target: String(target || "").slice(0, 200) }
        })
      );
    } catch (_) {
      // Ignore cross-realm dispatch issues
    }
  }

  // Sync runtime config from isolated content script.
  window.addEventListener("shieldpad:config", (event) => {
    const cfg = event && event.detail;
    if (!cfg || typeof cfg !== "object") return;
    if (typeof cfg.enabled === "boolean") state.enabled = cfg.enabled;
    if (typeof cfg.blockPopups === "boolean") state.blockPopups = cfg.blockPopups;
  });

  // Track real trusted user gestures (pointer/touch/click/keydown).
  function recordUserGesture(event) {
    if (!event || !event.isTrusted) return;
    state.lastUserGestureAt = Date.now();
    state.lastUserGestureTarget = event.target || null;
  }

  ["pointerdown", "touchstart", "mousedown", "click", "keydown"].forEach((evt) => {
    window.addEventListener(evt, recordUserGesture, { capture: true, passive: true });
  });

  function parseURL(rawUrl) {
    if (!rawUrl || typeof rawUrl !== "string") return null;
    try {
      return new URL(rawUrl, window.location.href);
    } catch (_) {
      return null;
    }
  }

  function isLikelyAdOrPopupURL(rawUrl) {
    const trimmed = String(rawUrl || "").trim();
    if (!trimmed || trimmed === "about:blank" || trimmed.startsWith("javascript:")) {
      return true;
    }
    const parsed = parseURL(trimmed);
    if (!parsed) return true;
    if (AD_POPUP_DOMAIN_RE.test(parsed.hostname)) return true;
    if (/\/(?:popunder|popup[_-]?ad|adclick|clicktrack|out\.php|go\.php)\b/i.test(parsed.pathname)) {
      return true;
    }
    return false;
  }

  function isTrustedInteractiveTarget(node) {
    if (!node || !(node instanceof Element)) return false;
    const interactive = node.closest("a[href], button, input[type='submit'], input[type='button'], [role='button'], [role='link']");
    if (!interactive) return false;
    const style = window.getComputedStyle(interactive);
    if (parseFloat(style.opacity || "1") < 0.05) return false;
    const rect = interactive.getBoundingClientRect();
    // Reject invisible full-screen clickjacking overlays covering >65% of the viewport.
    if (
      rect.width > window.innerWidth * 0.65 &&
      rect.height > window.innerHeight * 0.65 &&
      (style.position === "fixed" || style.position === "absolute")
    ) {
      return false;
    }
    return true;
  }

  function createDummyWindow() {
    const noop = () => {};
    const dummyDoc = {
      open: noop,
      close: noop,
      write: noop,
      writeln: noop,
      createElement: () => ({ style: {}, setAttribute: noop, appendChild: noop })
    };
    const dummy = {
      closed: false,
      focus: noop,
      blur: noop,
      close() {
        this.closed = true;
      },
      postMessage: noop,
      addEventListener: noop,
      removeEventListener: noop,
      document: dummyDoc,
      location: { href: "about:blank", assign: noop, replace: noop }
    };
    return dummy;
  }

  // 1) Guard window.open against unsolicited popups, popunders, and ad redirects.
  const nativeOpen = window.open;
  if (typeof nativeOpen === "function") {
    const guardedOpen = function (url, target, features) {
      if (!state.enabled || !state.blockPopups) {
        return nativeOpen.apply(this, arguments);
      }

      const now = Date.now();
      const urlStr = url == null ? "" : String(url);
      const parsed = parseURL(urlStr);
      const hasRecentGesture = now - state.lastUserGestureAt <= 750;
      const isSameOrigin = parsed ? parsed.origin === window.location.origin : false;
      const isTrustedHost = parsed ? TRUSTED_POPUP_HOST_RE.test(parsed.hostname) : false;

      // Always block known popup/ad domains even if clicked.
      if (parsed && AD_POPUP_DOMAIN_RE.test(parsed.hostname)) {
        notifyBlocked("popup-domain", parsed.hostname);
        return createDummyWindow();
      }

      // Block unsolicited popups (no recent trusted user tap).
      if (!hasRecentGesture) {
        notifyBlocked("popup-unsolicited", urlStr || "about:blank");
        return createDummyWindow();
      }

      // Block rapid-fire popup bursts (e.g. multiple tabs opened from one tap).
      if (now - state.lastAllowedPopupAt < 1500) {
        notifyBlocked("popup-burst", urlStr || "about:blank");
        return createDummyWindow();
      }

      // Allow same-origin or trusted OAuth/payment popups when triggered from a real control.
      if (isSameOrigin || isTrustedHost) {
        state.lastAllowedPopupAt = now;
        return nativeOpen.apply(this, arguments);
      }

      // Block suspicious about:blank or ad-redirect URLs, or cross-origin popups
      // fired from clicking non-link areas (common video-player popunder trick).
      if (isLikelyAdOrPopupURL(urlStr) || !isTrustedInteractiveTarget(state.lastUserGestureTarget)) {
        notifyBlocked("popup-hijack", urlStr || "about:blank");
        return createDummyWindow();
      }

      state.lastAllowedPopupAt = now;
      return nativeOpen.apply(this, arguments);
    };

    try {
      Object.defineProperty(window, "open", {
        configurable: true,
        writable: true,
        value: guardedOpen
      });
    } catch (_) {
      window.open = guardedOpen;
    }
  }

  // 2) Guard synthetic hidden <a target="_blank">.click() popunder technique.
  const nativeAnchorClick = HTMLAnchorElement.prototype.click;
  if (typeof nativeAnchorClick === "function") {
    HTMLAnchorElement.prototype.click = function () {
      if (state.enabled && state.blockPopups) {
        const href = this.getAttribute("href") || this.href || "";
        const opensNewTab = (this.target || "").toLowerCase() === "_blank";
        const isDetached = !this.isConnected;
        const rect = this.isConnected ? this.getBoundingClientRect() : { width: 0, height: 0 };
        const isInvisible = rect.width === 0 || rect.height === 0;
        const hasRecentGesture = Date.now() - state.lastUserGestureAt <= 750;

        if (isLikelyAdOrPopupURL(href)) {
          notifyBlocked("synthetic-link-ad", href);
          return;
        }

        if (opensNewTab && (isDetached || isInvisible || !hasRecentGesture)) {
          const parsed = parseURL(href);
          const sameOrigin = parsed && parsed.origin === window.location.origin;
          if (!sameOrigin) {
            notifyBlocked("synthetic-popup-link", href);
            return;
          }
        }
      }
      return nativeAnchorClick.apply(this, arguments);
    };
  }

  // 3) Throttle abusive alert/confirm/prompt spam loops on scam pages.
  ["alert", "confirm", "prompt"].forEach((fnName) => {
    const original = window[fnName];
    if (typeof original !== "function") return;
    window[fnName] = function () {
      if (state.enabled && state.blockPopups) {
        const now = Date.now();
        state.dialogTimestamps = state.dialogTimestamps.filter((t) => now - t < 5000);
        if (state.dialogTimestamps.length >= 2) {
          notifyBlocked("dialog-spam", fnName);
          return fnName === "confirm" ? false : undefined;
        }
        state.dialogTimestamps.push(now);
      }
      return original.apply(this, arguments);
    };
  });
})();
