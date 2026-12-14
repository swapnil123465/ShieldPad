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
  const AD_POPUP_DOMAIN_RE = /(?:^|\.)(?:popads\.net|popcash\.net|propellerads\.com|propellerclick\.com|propellerpops\.com|adsterra\.com|highperformanceformat\.com|topcreativeformat\.com|profitabledisplaynetwork\.com|profitablegatecpm\.com|effectivegatecpm\.com|exoclick\.com|exosrv\.com|realsrv\.com|juicyads\.com|trafficjunky\.net|trafficstars\.com|hilltopads\.(?:net|com)|clickadu\.com|admaven\.com|ad-maven\.com|monetag\.com|onclicka\.com|onclickperformance\.com|onclickmax\.com|galaksion\.com|zeropark\.com|pushground\.com|evadav\.com|richpush\.co|bidvertiser\.com|adcash\.com|acscdn\.com|popmyads\.com|popunder\.net|plugrush\.com|clickadilla\.com|twinred\.com|tsyndicate\.com|doubleclick\.net|googlesyndication\.com|taboola\.com|outbrain\.com|mgid\.com|revcontent\.com|adf\.ly|shorte\.st|ouo\.io|bet365\.|1xbet\.|melbet\.|parimatch\.|stake\.com|mostbet\.|dafa|waptap\.|realsrv\.|syndication\.|adtng\.com|pemsrv\.com|magsrv\.com|bidgear\.com|adskeeper\.|clksite\.com|onclkds\.com|deloplen\.com|dolohen\.com|pushame\.com|notifpush\.com|propu\.sh|alwingulla\.com|grookilteepsou\.net|whecloud\.com|thubanoa\.com|inpagepush\.com)$/i;

  // Trusted OAuth / checkout / identity popups allowed on explicit user tap.
  const TRUSTED_POPUP_HOST_RE = /(?:^|\.)(?:accounts\.google\.com|appleid\.apple\.com|login\.microsoftonline\.com|login\.live\.com|github\.com|gitlab\.com|auth0\.com|okta\.com|paypal\.com|checkout\.stripe\.com|stripe\.com|razorpay\.com|discord\.com)$/i;

  // Popunder / click-hijack code signatures inside dynamically registered event listeners.
  const POPUNDER_HANDLER_RE = /(?:window\.open|popunder|popads|popcash|propeller|monetag|adsterra|exoclick|clickadu|hilltop|aclib|adcash|BetterJsPop|zfgloaded|createElement\s*\(\s*['"]a['"]\s*\)|createElement\s*\(\s*['"]form['"]\s*\)|_blank|blur\(\)\s*;\s*window\.focus)/i;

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
    // Handle common 2-part TLDs like .co.in, .co.uk, .com.au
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

  // Track trusted user taps and snapshot the exact visible anchor under the user's finger.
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

  // 1) AdGuard-style scriptlet traps: neuter common popunder loader globals before scripts use them.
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
            notifyBlocked("popunder-global", prop);
          }
        });
      }
    } catch (_) {
      // Property may be non-configurable on some sites
    }
  }

  // 2) AdGuard-style prevent-addEventListener: stop document/window click-hijacking popunder listeners.
  const HIJACK_EVENTS = new Set(["click", "mousedown", "mouseup", "touchstart", "touchend", "pointerdown", "pointerup"]);
  const nativeAddEventListener = EventTarget.prototype.addEventListener;
  if (typeof nativeAddEventListener === "function") {
    EventTarget.prototype.addEventListener = function (type, listener, options) {
      if (
        state.enabled &&
        state.blockPopups &&
        state.strictMode &&
        typeof type === "string" &&
        HIJACK_EVENTS.has(type.toLowerCase()) &&
        (this === window || this === document || this === document.documentElement || this === document.body)
      ) {
        const fnText =
          typeof listener === "function"
            ? Function.prototype.toString.call(listener)
            : listener && typeof listener.handleEvent === "function"
              ? Function.prototype.toString.call(listener.handleEvent)
              : "";

        if (fnText && POPUNDER_HANDLER_RE.test(fnText)) {
          notifyBlocked("click-hijack-listener", type);
          return;
        }
      }
      return nativeAddEventListener.apply(this, arguments);
    };
  }

  // 3) Strict zero-trust window.open blocker.
  const nativeOpen = window.open;
  if (typeof nativeOpen === "function") {
    const guardedOpen = function (url) {
      if (!state.enabled || !state.blockPopups) {
        return nativeOpen.apply(this, arguments);
      }

      const now = Date.now();
      const urlStr = url == null ? "" : String(url).trim();
      const parsed = parseURL(urlStr);
      const hasRecentGesture = now - state.lastUserGestureAt <= 750;
      const pageHost = window.location.hostname;
      const targetHost = parsed ? parsed.hostname : "";
      const sameSite = isSameSite(targetHost, pageHost);
      const trustedHost = targetHost ? TRUSTED_POPUP_HOST_RE.test(targetHost) : false;

      // Always block known ad/popup URLs, empty/about:blank/javascript popups, and unsolicited popups.
      if (isLikelyAdOrPopupURL(urlStr)) {
        notifyBlocked("popup-ad-url", targetHost || urlStr || "about:blank");
        return createDummyWindow();
      }

      if (!hasRecentGesture) {
        notifyBlocked("popup-unsolicited", targetHost || urlStr);
        return createDummyWindow();
      }

      // Block rapid popup bursts.
      if (now - state.lastAllowedPopupAt < 1800) {
        notifyBlocked("popup-burst", targetHost || urlStr);
        return createDummyWindow();
      }

      // Always allow trusted OAuth/payment popups on explicit user tap.
      if (trustedHost) {
        state.lastAllowedPopupAt = now;
        return nativeOpen.apply(this, arguments);
      }

      // In Strict Mode (default ON):
      // Block ANY cross-origin window.open UNLESS the user literally tapped a visible <a>
      // whose href points to that exact same destination host.
      if (state.strictMode) {
        if (!sameSite) {
          const matchesTappedLink =
            Boolean(state.lastTappedAnchorHost) && isSameSite(state.lastTappedAnchorHost, targetHost);
          if (!matchesTappedLink) {
            notifyBlocked("popup-cross-origin", targetHost || urlStr);
            return createDummyWindow();
          }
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

  // 4) Block synthetic hidden/programmatic <a target="_blank">.click() popups (used heavily on hdhub4u/streaming sites).
  const nativeAnchorClick = HTMLAnchorElement.prototype.click;
  if (typeof nativeAnchorClick === "function") {
    HTMLAnchorElement.prototype.click = function () {
      if (state.enabled && state.blockPopups) {
        const href = this.getAttribute("href") || this.href || "";
        const parsed = parseURL(href);
        const targetHost = parsed ? parsed.hostname : "";
        const sameSite = isSameSite(targetHost, window.location.hostname);
        const opensNewTab = (this.target || "").toLowerCase() === "_blank";
        const isDetached = !this.isConnected;
        const rect = this.isConnected ? this.getBoundingClientRect() : { width: 0, height: 0 };
        const isInvisible = rect.width < 2 || rect.height < 2;

        if (isLikelyAdOrPopupURL(href)) {
          notifyBlocked("synthetic-link-ad", targetHost || href);
          return;
        }

        // In Strict Mode, block ALL programmatic cross-origin a.click() calls (real user taps
        // trigger native browser navigation without calling JS anchor.click()).
        if (state.strictMode && !sameSite && !TRUSTED_POPUP_HOST_RE.test(targetHost)) {
          notifyBlocked("synthetic-cross-origin-link", targetHost || href);
          return;
        }

        if (opensNewTab && (isDetached || isInvisible)) {
          notifyBlocked("synthetic-hidden-link", targetHost || href);
          return;
        }
      }
      return nativeAnchorClick.apply(this, arguments);
    };
  }

  // 5) Block hidden <form target="_blank">.submit() popunder bypasses (Monetag / PropellerAds / Adsterra).
  const nativeFormSubmit = HTMLFormElement.prototype.submit;
  if (typeof nativeFormSubmit === "function") {
    HTMLFormElement.prototype.submit = function () {
      if (state.enabled && state.blockPopups) {
        const action = this.getAttribute("action") || this.action || "";
        const target = (this.getAttribute("target") || this.target || "").toLowerCase();
        const parsed = parseURL(action);
        const targetHost = parsed ? parsed.hostname : "";
        const sameSite = isSameSite(targetHost, window.location.hostname);
        const isDetached = !this.isConnected;

        if (
          isLikelyAdOrPopupURL(action) ||
          (target === "_blank" && (!sameSite || isDetached) && !TRUSTED_POPUP_HOST_RE.test(targetHost))
        ) {
          notifyBlocked("form-popunder", targetHost || action);
          return;
        }
      }
      return nativeFormSubmit.apply(this, arguments);
    };
  }

  // 6) Capture-phase link guard: stop clickjacking overlays or hijacked <a target="_blank"> ad links
  // BEFORE the browser follows a malicious overlay anchor.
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
        notifyBlocked("clicked-ad-link", href);
        return;
      }

      // Detect invisible / full-viewport clickjacking <a> overlay covering a real icon/button.
      const style = window.getComputedStyle(anchor);
      const rect = anchor.getBoundingClientRect();
      const vw = window.innerWidth;
      const vh = window.innerHeight;
      const isOverlayPos = style.position === "fixed" || style.position === "absolute";
      const isTransparent = parseFloat(style.opacity || "1") <= 0.08;
      const isGiantEmpty =
        isOverlayPos &&
        vw > 0 &&
        vh > 0 &&
        rect.width >= vw * 0.5 &&
        rect.height >= vh * 0.5 &&
        (anchor.textContent || "").trim().length < 15 &&
        !anchor.querySelector("img, video, svg");

      if (isTransparent || isGiantEmpty) {
        const parsed = parseURL(href);
        if (!parsed || !isSameSite(parsed.hostname, window.location.hostname)) {
          event.preventDefault();
          event.stopImmediatePropagation();
          anchor.remove();
          notifyBlocked("clickjack-anchor", href);
        }
      }
    },
    true
  );

  // 7) Throttle abusive alert/confirm/prompt spam loops on scam pages.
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
