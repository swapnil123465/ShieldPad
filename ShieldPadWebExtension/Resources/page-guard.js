(() => {
  "use strict";

  if (window.__shieldPadPageGuardInstalled) return;
  window.__shieldPadPageGuardInstalled = true;

  const state = {
    enabled: true,
    blockPopups: true,
    strictMode: true,
    lastUserGestureAt: 0,
    lastUserGestureTarget: null,
    lastTappedAnchorHref: "",
    lastTappedAnchorHost: "",
    lastAllowedPopupAt: 0,
    dialogTimestamps: []
  };

  // Curated popup, popunder, redirector, and malvertising domain patterns.
  const AD_POPUP_DOMAIN_RE = /(?:^|\.)(?:popads\.net|popcash\.net|propellerads\.com|propellerclick\.com|propellerpops\.com|adsterra\.com|highperformanceformat\.com|topcreativeformat\.com|profitabledisplaynetwork\.com|profitablegatecpm\.com|effectivegatecpm\.com|exoclick\.com|exosrv\.com|realsrv\.com|juicyads\.com|trafficjunky\.net|trafficstars\.com|hilltopads\.(?:net|com)|clickadu\.com|admaven\.com|ad-maven\.com|monetag\.com|onclicka\.com|onclickperformance\.com|onclickmax\.com|galaksion\.com|zeropark\.com|pushground\.com|evadav\.com|richpush\.co|bidvertiser\.com|adcash\.com|acscdn\.com|popmyads\.com|popunder\.net|plugrush\.com|clickadilla\.com|twinred\.com|tsyndicate\.com|doubleclick\.net|googlesyndication\.com|taboola\.com|outbrain\.com|mgid\.com|revcontent\.com|adf\.ly|shorte\.st|ouo\.io|bet365\.|1xbet\.|melbet\.|parimatch\.|stake\.com|mostbet\.|waptap\.|adtng\.com|pemsrv\.com|magsrv\.com|bidgear\.com|adskeeper\.|clksite\.com|onclkds\.com|deloplen\.com|dolohen\.com|pushame\.com|notifpush\.com|propu\.sh|alwingulla\.com|grookilteepsou\.net|whecloud\.com|thubanoa\.com|inpagepush\.com)$/i;

  // Trusted OAuth / checkout / identity popups allowed on explicit user tap.
  const TRUSTED_POPUP_HOST_RE = /(?:^|\.)(?:accounts\.google\.com|appleid\.apple\.com|login\.microsoftonline\.com|login\.live\.com|github\.com|gitlab\.com|auth0\.com|okta\.com|paypal\.com|checkout\.stripe\.com|stripe\.com|razorpay\.com|discord\.com)$/i;

  function notifyBlocked(kind, target, fullUrl) {
    try {
      window.dispatchEvent(
        new CustomEvent("shieldpad:blocked", {
          detail: {
            kind,
            target: String(target || "").slice(0, 200),
            url: String(fullUrl || "").slice(0, 500)
          }
        })
      );
    } catch (_) {
      // Ignore cross-realm dispatch issues
    }
  }

  window.addEventListener("shieldpad:config", (event) => {
    const cfg = event && event.detail;
    if (!cfg || typeof cfg !== "object") return;
    if (typeof cfg.enabled === "boolean") state.enabled = cfg.enabled;
    if (typeof cfg.blockPopups === "boolean") state.blockPopups = cfg.blockPopups;
    if (typeof cfg.strictMode === "boolean") state.strictMode = cfg.strictMode;
  });

  function parseURL(rawUrl) {
    if (!rawUrl || typeof rawUrl !== "string") return null;
    try {
      return new URL(rawUrl, window.location.href);
    } catch (_) {
      return null;
    }
  }

  function rootDomain(hostname) {
    const clean = String(hostname || "").toLowerCase().replace(/^www\./, "");
    const parts = clean.split(".");
    if (parts.length <= 2) return clean;
    const lastTwo = parts.slice(-2).join(".");
    if (/^(?:co|com|org|net|gov|edu)\.[a-z]{2}$/.test(lastTwo) && parts.length >= 3) {
      return parts.slice(-3).join(".");
    }
    return lastTwo;
  }

  function isSameSite(hostA, hostB) {
    if (!hostA || !hostB) return false;
    return rootDomain(hostA) === rootDomain(hostB);
  }

  function isLikelyAdOrPopupURL(rawUrl) {
    const trimmed = String(rawUrl || "").trim();
    if (!trimmed || trimmed === "about:blank" || trimmed.startsWith("javascript:")) {
      return true;
    }
    const parsed = parseURL(trimmed);
    if (!parsed) return true;
    if (AD_POPUP_DOMAIN_RE.test(parsed.hostname)) return true;
    if (/\/(?:popunder|popup[_-]?ad|adclick|clicktrack|out\.php|go\.php|afu\.php|redirect\.php|click\.php)\b/i.test(parsed.pathname)) {
      return true;
    }
    if (/[?&](?:zoneid|popunder|clickid|ad_id|campaign_id|subid|aff_id|bannerid)=/i.test(parsed.search)) {
      return true;
    }
    return false;
  }

  function createDummyWindow() {
    const noop = () => {};
    const dummyDoc = {
      open: noop,
      close: noop,
      write: noop,
      writeln: noop,
      body: { appendChild: noop },
      head: { appendChild: noop },
      createElement: () => ({ style: {}, setAttribute: noop, appendChild: noop, click: noop })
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

  function recordUserGesture(event) {
    if (!event || !event.isTrusted) return;
    state.lastUserGestureAt = Date.now();
    state.lastUserGestureTarget = event.target || null;
    state.lastTappedAnchorHref = "";
    state.lastTappedAnchorHost = "";

    const target = event.target;
    if (target instanceof Element) {
      const anchor = target.closest("a[href]");
      if (anchor) {
        const href = anchor.getAttribute("href") || anchor.href || "";
        const parsed = parseURL(href);
        if (parsed && (parsed.protocol === "http:" || parsed.protocol === "https:")) {
          state.lastTappedAnchorHref = parsed.href;
          state.lastTappedAnchorHost = parsed.hostname;
        }
      }
    }
  }

  ["pointerdown", "touchstart", "mousedown", "click", "keydown"].forEach((evt) => {
    window.addEventListener(evt, recordUserGesture, { capture: true, passive: true });
  });

  // 1) Anti-adblock defusal (AdGuard set-constant style) so sites don't show "Disable Adblocker" walls.
  const ANTI_ADBLOCK_CONSTANTS = [
    ["canRunAds", true],
    ["isAdBlockActive", false],
    ["adBlockEnabled", false],
    ["adblock", false],
    ["noBlocker", true],
    ["google_ad_status", 1]
  ];
  for (const [key, val] of ANTI_ADBLOCK_CONSTANTS) {
    try {
      if (!(key in window)) {
        Object.defineProperty(window, key, {
          configurable: true,
          get() {
            return val;
          },
          set() {}
        });
      }
    } catch (_) {}
  }

  // Stub FuckAdBlock / BlockAdBlock detector libraries cleanly.
  const noopAdblockDetector = {
    onDetected() { return this; },
    onNotDetected(fn) {
      if (typeof fn === "function") setTimeout(fn, 0);
      return this;
    },
    on(detected, fn) {
      if (!detected && typeof fn === "function") setTimeout(fn, 0);
      return this;
    },
    check() { return false; },
    setOption() { return this; }
  };
  for (const detectorName of ["fuckAdBlock", "blockAdBlock", "sniffAdBlock"]) {
    try {
      Object.defineProperty(window, detectorName, {
        configurable: true,
        get() { return noopAdblockDetector; },
        set() {}
      });
    } catch (_) {}
  }

  // 2) Block spammy web push notification prompts (Notification.requestPermission & PushManager.subscribe).
  try {
    if (typeof window.Notification !== "undefined") {
      Object.defineProperty(window.Notification, "permission", {
        configurable: true,
        get() { return "denied"; }
      });
      window.Notification.requestPermission = function (cb) {
        notifyBlocked("push-notification-prompt", window.location.hostname, "");
        if (typeof cb === "function") {
          try { cb("denied"); } catch (_) {}
        }
        return Promise.resolve("denied");
      };
    }
    if (typeof window.PushManager !== "undefined" && window.PushManager.prototype) {
      window.PushManager.prototype.subscribe = function () {
        notifyBlocked("push-subscribe", window.location.hostname, "");
        return Promise.reject(new DOMException("Notifications blocked by ShieldPad", "NotAllowedError"));
      };
    }
  } catch (_) {}

  // 3) Neuter known popunder loader globals before ad scripts initialize them.
  const POPUNDER_GLOBALS = [
    "PopAds",
    "_pop",
    "popns",
    "aclib",
    "BetterJsPop",
    "ExoLoader",
    "zfgloadedpopup",
    "zfgloadedpushopt",
    "adcashMacros",
    "PuConfig",
    "popMagic",
    "puShown"
  ];
  for (const prop of POPUNDER_GLOBALS) {
    try {
      if (!(prop in window)) {
        Object.defineProperty(window, prop, {
          configurable: true,
          get() {
            return undefined;
          },
          set() {
            notifyBlocked("popunder-global", prop, "");
          }
        });
      }
    } catch (_) {}
  }

  // Note: We intentionally do NOT block EventTarget.prototype.addEventListener so legitimate
  // site buttons (WordPress/jQuery/React click handlers that share a bundle or trigger alongside
  // popunders) ALWAYS fire normally, while window.open / synthetic a.click / hidden form.submit
  // and native WKUIDelegate/WebChromeClient firewalls intercept and block ONLY the popup calls.

  // 2) Strict zero-trust window.open blocker (reports full URL so Shield Browser can show "Allow Once").
  const nativeOpen = window.open;
  if (typeof nativeOpen === "function") {
    const guardedOpen = function (url) {
      if (!state.enabled || !state.blockPopups) {
        return nativeOpen.apply(this, arguments);
      }

      const now = Date.now();
      const urlStr = url == null ? "" : String(url).trim();
      const parsed = parseURL(urlStr);
      const fullHref = parsed && (parsed.protocol === "http:" || parsed.protocol === "https:") ? parsed.href : "";
      const hasRecentGesture = now - state.lastUserGestureAt <= 2500;
      const pageHost = window.location.hostname;
      const targetHost = parsed ? parsed.hostname : "";
      const sameSite = isSameSite(targetHost, pageHost);
      const trustedHost = targetHost ? TRUSTED_POPUP_HOST_RE.test(targetHost) : false;

      if (isLikelyAdOrPopupURL(urlStr)) {
        notifyBlocked("popup-ad-url", targetHost || urlStr || "about:blank", "");
        return createDummyWindow();
      }

      // In Relaxed mode, allow non-ad window.open calls (such as delayed verify/download buttons).
      if (!state.strictMode) {
        state.lastAllowedPopupAt = now;
        return nativeOpen.apply(this, arguments);
      }

      if (!hasRecentGesture) {
        notifyBlocked("popup-unsolicited", targetHost || urlStr, fullHref);
        return createDummyWindow();
      }

      if (now - state.lastAllowedPopupAt < 1800) {
        notifyBlocked("popup-burst", targetHost || urlStr, fullHref);
        return createDummyWindow();
      }

      if (trustedHost) {
        state.lastAllowedPopupAt = now;
        return nativeOpen.apply(this, arguments);
      }

      if (state.strictMode && !sameSite) {
        const matchesTappedLink =
          Boolean(state.lastTappedAnchorHost) && isSameSite(state.lastTappedAnchorHost, targetHost);
        if (!matchesTappedLink) {
          notifyBlocked("popup-cross-origin", targetHost || urlStr, fullHref);
          return createDummyWindow();
        }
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

  // 4) Block synthetic hidden/detached <a target="_blank">.click() popunders while keeping real visible button clicks working.
  const nativeAnchorClick = HTMLAnchorElement.prototype.click;
  if (typeof nativeAnchorClick === "function") {
    HTMLAnchorElement.prototype.click = function () {
      if (state.enabled && state.blockPopups) {
        const href = (this.getAttribute("href") || this.href || "").trim();

        // Always allow genuine file downloads (<a download="...">, blob:, data:).
        if (this.hasAttribute("download") || href.startsWith("blob:") || href.startsWith("data:")) {
          return nativeAnchorClick.apply(this, arguments);
        }

        const parsed = parseURL(href);
        const fullHref = parsed && (parsed.protocol === "http:" || parsed.protocol === "https:") ? parsed.href : "";
        const targetHost = parsed ? parsed.hostname : "";
        const sameSite = isSameSite(targetHost, window.location.hostname);
        const opensNewTab = (this.target || "").toLowerCase() === "_blank";
        const isDetached = !this.isConnected;
        const rect = this.isConnected ? this.getBoundingClientRect() : { width: 0, height: 0 };
        const isInvisible = rect.width < 2 || rect.height < 2;

        if (isLikelyAdOrPopupURL(href)) {
          notifyBlocked("synthetic-link-ad", targetHost || href, "");
          return;
        }

        if (!state.strictMode) {
          return nativeAnchorClick.apply(this, arguments);
        }

        if (!sameSite && (isDetached || isInvisible) && !TRUSTED_POPUP_HOST_RE.test(targetHost)) {
          notifyBlocked("synthetic-cross-origin-link", targetHost || href, fullHref);
          return;
        }

        if (opensNewTab && (isDetached || isInvisible)) {
          notifyBlocked("synthetic-hidden-link", targetHost || href, fullHref);
          return;
        }
      }
      return nativeAnchorClick.apply(this, arguments);
    };
  }

  // 5) Block hidden/detached <form target="_blank">.submit() popunders (allows real visible forms).
  const nativeFormSubmit = HTMLFormElement.prototype.submit;
  if (typeof nativeFormSubmit === "function") {
    HTMLFormElement.prototype.submit = function () {
      if (state.enabled && state.blockPopups) {
        const action = this.getAttribute("action") || this.action || "";
        const target = (this.getAttribute("target") || this.target || "").toLowerCase();
        const parsed = parseURL(action);
        const fullHref = parsed && (parsed.protocol === "http:" || parsed.protocol === "https:") ? parsed.href : "";
        const targetHost = parsed ? parsed.hostname : "";
        const sameSite = isSameSite(targetHost, window.location.hostname);
        const isDetached = !this.isConnected;

        if (isLikelyAdOrPopupURL(action)) {
          notifyBlocked("form-popunder", targetHost || action, "");
          return;
        }

        if (state.strictMode && target === "_blank" && isDetached && !sameSite && !TRUSTED_POPUP_HOST_RE.test(targetHost)) {
          notifyBlocked("form-popunder", targetHost || action, fullHref);
          return;
        }
      }
      return nativeFormSubmit.apply(this, arguments);
    };
  }

  // 6) Capture-phase guard for obvious ad links and giant invisible clickjacking <a> overlays only.
  window.addEventListener(
    "click",
    (event) => {
      if (!state.enabled || !state.blockPopups || !event.isTrusted) return;
      const target = event.target;
      if (!(target instanceof Element)) return;

      const anchor = target.closest("a[href]");
      if (!anchor) return;

      const href = anchor.getAttribute("href") || anchor.href || "";
      if (isLikelyAdOrPopupURL(href)) {
        event.preventDefault();
        event.stopImmediatePropagation();
        notifyBlocked("clicked-ad-link", href, "");
        return;
      }

      const style = window.getComputedStyle(anchor);
      const rect = anchor.getBoundingClientRect();
      const vw = window.innerWidth;
      const vh = window.innerHeight;
      const isOverlayPos = style.position === "fixed" || style.position === "absolute";
      const isTransparent = parseFloat(style.opacity || "1") <= 0.05;
      const isGiantEmpty =
        isOverlayPos &&
        vw > 0 &&
        vh > 0 &&
        rect.width >= vw * 0.65 &&
        rect.height >= vh * 0.65 &&
        (anchor.textContent || "").trim().length < 10 &&
        !anchor.querySelector("img, video, svg, button");

      if (isTransparent || isGiantEmpty) {
        const parsed = parseURL(href);
        if (!parsed || !isSameSite(parsed.hostname, window.location.hostname)) {
          event.preventDefault();
          event.stopImmediatePropagation();
          anchor.remove();
          notifyBlocked("clickjack-anchor", href, "");
        }
      }
    },
    true
  );

  // 7) Throttle abusive alert/confirm/prompt spam loops.
  ["alert", "confirm", "prompt"].forEach((fnName) => {
    const original = window[fnName];
    if (typeof original !== "function") return;
    window[fnName] = function () {
      if (state.enabled && state.blockPopups) {
        const now = Date.now();
        state.dialogTimestamps = state.dialogTimestamps.filter((t) => now - t < 5000);
        if (state.dialogTimestamps.length >= 2) {
          notifyBlocked("dialog-spam", fnName, "");
          return fnName === "confirm" ? false : undefined;
        }
        state.dialogTimestamps.push(now);
      }
      return original.apply(this, arguments);
    };
  });
})();
