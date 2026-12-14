(() => {
  "use strict";

  if (window.__shieldPadContentInstalled) return;
  window.__shieldPadContentInstalled = true;

  const api = typeof browser !== "undefined" ? browser : chrome;
  const hostname = (window.location.hostname || "").replace(/^www\./i, "").toLowerCase();

  let config = {
    enabledOnSite: true,
    blockPopups: true,
    strictMode: true,
    blockCosmetic: true,
    blockAnnoyances: true,
    zappedSelectors: []
  };

  let blockedThisPage = 0;
  let pendingReportCount = 0;
  let reportTimer = null;
  let scanScheduled = false;
  let zapperActive = false;
  let zapperCleanup = null;

  const COSMETIC_SELECTORS = [
    "ins.adsbygoogle",
    ".adsbygoogle",
    "[id^='google_ads_iframe']",
    "[id^='div-gpt-ad']",
    "[data-ad-slot]",
    "[data-ad-client]",
    "[data-google-query-id]",
    ".taboola-widget",
    "[id^='taboola-']",
    ".OUTBRAIN",
    ".mgbox",
    ".revcontent",
    ".ad-banner",
    ".ad-container",
    ".ad-wrapper",
    ".ad-slot",
    ".ad-unit",
    ".sticky-ad",
    ".floating-ad",
    ".popup-ad",
    ".interstitial-ad",
    ".sponsored-ad",
    ".ad-overlay",
    ".popunder",
    "[id^='ad-']",
    "[id*='ads_banner']",
    "[class*='sticky-banner']",
    "[class*='floating-banner']",
    "[class*='inpage-push']",
    "iframe[src*='doubleclick.net']",
    "iframe[src*='googlesyndication.com']",
    "iframe[src*='adnxs.com']",
    "iframe[src*='amazon-adsystem.com']",
    "iframe[src*='taboola.com']",
    "iframe[src*='outbrain.com']",
    "iframe[src*='popads.net']",
    "iframe[src*='exoclick.com']",
    "iframe[src*='adsterra.com']",
    "iframe[src*='propeller']",
    "iframe[src*='highperformanceformat']",
    "iframe[src*='topcreativeformat']",
    "iframe[src*='bidgear.com']",
    "iframe[src*='magsrv.com']",
    "iframe[src*='pemsrv.com']"
  ];

  const ANNOYANCE_SELECTORS = [
    "#onetrust-banner-sdk",
    "#onetrust-consent-sdk",
    ".onetrust-pc-dark-filter",
    "#CybotCookiebotDialog",
    "#CybotCookiebotDialogBodyUnderlay",
    ".fc-consent-root",
    ".qc-cmp2-container",
    "#didomi-host",
    "[id^='sp_message_container_']",
    ".cookie-banner",
    ".cookie-consent-banner",
    ".newsletter-popup",
    ".newsletter-modal",
    ".exit-intent-popup",
    ".subscribe-overlay",
    ".fc-ab-root",
    ".adblock-modal"
  ];

  const AD_IFRAME_SRC_RE = /(?:doubleclick\.net|googlesyndication\.com|adnxs\.com|amazon-adsystem\.com|taboola\.com|outbrain\.com|criteo\.|popads\.net|popcash\.net|propellerads\.com|exoclick\.com|adsterra\.com|mgid\.com|revcontent\.com|hilltopads\.|clickadu\.com|admaven\.com|monetag\.com|highperformanceformat\.|topcreativeformat\.|bidgear\.com|magsrv\.com|pemsrv\.com|adtng\.com|realsrv\.com|tsyndicate\.com)/i;

  function queueBlockedReport(count = 1) {
    blockedThisPage += count;
    pendingReportCount += count;
    if (reportTimer) return;
    reportTimer = setTimeout(() => {
      const delta = pendingReportCount;
      pendingReportCount = 0;
      reportTimer = null;
      api.runtime.sendMessage({ type: "INCREMENT_BLOCKED", count: delta }).catch(() => {});
    }, 350);
  }

  function pushConfigToPageGuard() {
    window.dispatchEvent(
      new CustomEvent("shieldpad:config", {
        detail: {
          enabled: config.enabledOnSite,
          blockPopups: config.blockPopups,
          strictMode: config.strictMode
        }
      })
    );
  }

  // Listen for blocked popup notifications from MAIN-world page-guard.js
  window.addEventListener("shieldpad:blocked", () => {
    queueBlockedReport(1);
  });

  function applyCosmeticStyle() {
    const existing = document.getElementById("shieldpad-cosmetic-style");
    if (!config.enabledOnSite) {
      if (existing) existing.remove();
      return;
    }

    const selectors = [];
    if (config.blockCosmetic) selectors.push(...COSMETIC_SELECTORS);
    if (config.blockAnnoyances) selectors.push(...ANNOYANCE_SELECTORS);
    if (Array.isArray(config.zappedSelectors) && config.zappedSelectors.length > 0) {
      selectors.push(...config.zappedSelectors);
    }

    if (selectors.length === 0) {
      if (existing) existing.remove();
      return;
    }

    const css = `${selectors.join(",\n")} {\n  display: none !important;\n  visibility: hidden !important;\n  pointer-events: none !important;\n}\n`;
    const styleEl = existing || document.createElement("style");
    styleEl.id = "shieldpad-cosmetic-style";
    styleEl.textContent = css;
    if (!styleEl.isConnected) {
      (document.head || document.documentElement).appendChild(styleEl);
    }
  }

  function unlockBodyScroll() {
    const targets = [document.documentElement, document.body].filter(Boolean);
    for (const el of targets) {
      const computed = window.getComputedStyle(el);
      if (computed.overflow === "hidden" || computed.overflowY === "hidden") {
        el.style.setProperty("overflow", "auto", "important");
        el.style.setProperty("overflow-y", "auto", "important");
      }
    }
  }

  function neutralizeOverlaysAndAdFrames() {
    if (!config.enabledOnSite || !document.body) return;

    let removed = 0;

    // 1) Remove dynamically injected ad iframes
    if (config.blockCosmetic) {
      const iframes = document.querySelectorAll("iframe:not([data-shieldpad-checked])");
      for (const frame of iframes) {
        frame.setAttribute("data-shieldpad-checked", "1");
        const src = frame.getAttribute("src") || "";
        const idAndClass = `${frame.id || ""} ${typeof frame.className === "string" ? frame.className : ""}`;
        if (
          AD_IFRAME_SRC_RE.test(src) ||
          /(?:google_ads_iframe|aswift_|taboola|outbrain|ad_frame|popunder|adsterra|exoclick)/i.test(idAndClass)
        ) {
          frame.remove();
          removed += 1;
        }
      }
    }

    // 2) Neutralize transparent/empty clickjacking overlays (even with low z-index >= 10)
    if (config.blockPopups || config.blockCosmetic) {
      const vw = window.innerWidth;
      const vh = window.innerHeight;
      if (vw > 0 && vh > 0) {
        const candidates = document.querySelectorAll(
          "body > a, body > div, body > aside, body > section, a[target='_blank'], div[style*='fixed'], div[style*='z-index']"
        );
        for (const el of candidates) {
          if (el.id && el.id.startsWith("shieldpad-")) continue;
          const style = window.getComputedStyle(el);
          if (style.display === "none" || style.visibility === "hidden" || style.pointerEvents === "none") continue;
          if (style.position !== "fixed" && style.position !== "absolute") continue;

          const zIndex = parseInt(style.zIndex, 10);
          if (Number.isNaN(zIndex) || zIndex < 10) continue;

          const rect = el.getBoundingClientRect();
          const coversLargeArea = rect.width >= vw * 0.5 && rect.height >= vh * 0.5;
          if (!coversLargeArea) continue;

          const opacity = parseFloat(style.opacity || "1");
          const isTransparentBg =
            style.backgroundColor === "rgba(0, 0, 0, 0)" ||
            style.backgroundColor === "transparent";
          const textLen = (el.textContent || "").trim().length;
          const hasInteractiveForm = Boolean(el.querySelector("input, textarea, select, form, video"));

          // Transparent clickjacking trap sitting on top of the page (huge streaming-site trick)
          if (!hasInteractiveForm && (opacity <= 0.08 || (isTransparentBg && textLen < 20))) {
            el.remove();
            removed += 1;
            unlockBodyScroll();
            continue;
          }

          // Obvious ad/interstitial/anti-adblock overlay
          const marker = `${el.id || ""} ${typeof el.className === "string" ? el.className : ""}`;
          if (
            zIndex >= 500 &&
            /(?:popup-ad|ad-overlay|interstitial|popunder|fc-ab-root|adblock-modal|anti-adblock)/i.test(marker)
          ) {
            el.remove();
            removed += 1;
            unlockBodyScroll();
          }
        }
      }
    }

    if (removed > 0) {
      queueBlockedReport(removed);
    }
  }

  function scheduleScan() {
    if (scanScheduled || !config.enabledOnSite) return;
    scanScheduled = true;
    requestAnimationFrame(() => {
      scanScheduled = false;
      neutralizeOverlaysAndAdFrames();
    });
  }

  function buildSelectorForElement(el) {
    if (!el || el === document.body || el === document.documentElement) return null;
    if (el.id && /^[A-Za-z_][A-Za-z0-9_-]{1,60}$/.test(el.id)) {
      return `#${CSS.escape(el.id)}`;
    }
    const parts = [];
    let current = el;
    let depth = 0;
    while (current && current.nodeType === 1 && current !== document.body && depth < 4) {
      let part = current.tagName.toLowerCase();
      if (current.id && /^[A-Za-z_][A-Za-z0-9_-]{1,60}$/.test(current.id)) {
        parts.unshift(`#${CSS.escape(current.id)}`);
        break;
      }
      const classes = Array.from(current.classList || [])
        .filter((c) => c.length > 1 && c.length < 40 && !/^shieldpad-/.test(c))
        .slice(0, 2);
      if (classes.length > 0) {
        part += "." + classes.map((c) => CSS.escape(c)).join(".");
      } else if (current.parentElement) {
        const siblings = Array.from(current.parentElement.children).filter(
          (s) => s.tagName === current.tagName
        );
        if (siblings.length > 1) {
          part += `:nth-of-type(${siblings.indexOf(current) + 1})`;
        }
      }
      parts.unshift(part);
      current = current.parentElement;
      depth += 1;
    }
    return parts.join(" > ");
  }

  function stopZapper() {
    zapperActive = false;
    if (zapperCleanup) {
      zapperCleanup();
      zapperCleanup = null;
    }
  }

  function startZapper() {
    if (zapperActive || window !== window.top) return;
    zapperActive = true;

    const banner = document.createElement("div");
    banner.id = "shieldpad-zapper-banner";
    banner.style.cssText = [
      "position:fixed",
      "top:16px",
      "left:50%",
      "transform:translateX(-50%)",
      "z-index:2147483647",
      "background:#111827",
      "color:#ffffff",
      "font-family:-apple-system,BlinkMacSystemFont,sans-serif",
      "font-size:14px",
      "font-weight:600",
      "padding:10px 16px",
      "border-radius:999px",
      "box-shadow:0 8px 24px rgba(0,0,0,0.35)",
      "display:flex",
      "align-items:center",
      "gap:12px"
    ].join(";");
    banner.innerHTML = `<span>ShieldPad Zapper: Tap any ad or popup to hide it</span>`;

    const cancelBtn = document.createElement("button");
    cancelBtn.textContent = "Done";
    cancelBtn.style.cssText = [
      "background:#257DF5",
      "color:#fff",
      "border:none",
      "border-radius:999px",
      "padding:4px 12px",
      "font-size:13px",
      "font-weight:600",
      "cursor:pointer"
    ].join(";");
    cancelBtn.addEventListener("click", (e) => {
      e.preventDefault();
      e.stopPropagation();
      stopZapper();
    });
    banner.appendChild(cancelBtn);

    const highlight = document.createElement("div");
    highlight.id = "shieldpad-zapper-highlight";
    highlight.style.cssText = [
      "position:fixed",
      "pointer-events:none",
      "z-index:2147483646",
      "border:2px solid #257DF5",
      "background:rgba(37,125,245,0.18)",
      "border-radius:6px",
      "display:none"
    ].join(";");

    document.documentElement.appendChild(highlight);
    document.documentElement.appendChild(banner);

    function onMove(e) {
      const target = document.elementFromPoint(e.clientX, e.clientY);
      if (!target || target === banner || banner.contains(target) || target === highlight) {
        highlight.style.display = "none";
        return;
      }
      const r = target.getBoundingClientRect();
      highlight.style.display = "block";
      highlight.style.top = `${r.top}px`;
      highlight.style.left = `${r.left}px`;
      highlight.style.width = `${r.width}px`;
      highlight.style.height = `${r.height}px`;
    }

    function onClick(e) {
      if (e.target === banner || banner.contains(e.target)) return;
      e.preventDefault();
      e.stopPropagation();
      e.stopImmediatePropagation();

      const target = e.target;
      const selector = buildSelectorForElement(target);
      if (selector) {
        if (!config.zappedSelectors.includes(selector)) {
          config.zappedSelectors.push(selector);
        }
        applyCosmeticStyle();
        unlockBodyScroll();
        queueBlockedReport(1);
        api.runtime
          .sendMessage({
            type: "ADD_ZAPPED_SELECTOR",
            hostname,
            selector
          })
          .catch(() => {});
      }
      stopZapper();
    }

    function onKeyDown(e) {
      if (e.key === "Escape") stopZapper();
    }

    document.addEventListener("pointermove", onMove, true);
    document.addEventListener("click", onClick, true);
    document.addEventListener("keydown", onKeyDown, true);

    zapperCleanup = () => {
      document.removeEventListener("pointermove", onMove, true);
      document.removeEventListener("click", onClick, true);
      document.removeEventListener("keydown", onKeyDown, true);
      banner.remove();
      highlight.remove();
    };
  }

  api.runtime.onMessage.addListener((message, _sender, sendResponse) => {
    if (!message || typeof message !== "object") return;

    if (message.type === "START_ZAPPER") {
      startZapper();
      sendResponse({ ok: true });
      return;
    }

    if (message.type === "CONFIG_UPDATED" && message.config) {
      config = { ...config, ...message.config };
      pushConfigToPageGuard();
      applyCosmeticStyle();
      if (config.enabledOnSite) scheduleScan();
      sendResponse({ ok: true });
      return;
    }

    if (message.type === "GET_PAGE_STATS") {
      sendResponse({ blockedThisPage, hostname });
    }
  });

  async function init() {
    try {
      const response = await api.runtime.sendMessage({
        type: "GET_SITE_CONFIG",
        hostname
      });
      if (response && typeof response === "object") {
        config = {
          enabledOnSite: response.enabledOnSite !== false,
          blockPopups: response.blockPopups !== false,
          strictMode: response.strictMode !== false,
          blockCosmetic: response.blockCosmetic !== false,
          blockAnnoyances: response.blockAnnoyances !== false,
          zappedSelectors: Array.isArray(response.zappedSelectors) ? response.zappedSelectors : []
        };
      }
    } catch (_) {
      // Keep strict active defaults if service worker is waking up
    }

    pushConfigToPageGuard();
    applyCosmeticStyle();

    if (document.readyState === "loading") {
      document.addEventListener("DOMContentLoaded", scheduleScan, { once: true });
    } else {
      scheduleScan();
    }

    const observer = new MutationObserver(() => {
      scheduleScan();
    });

    const observeTarget = document.documentElement || document;
    observer.observe(observeTarget, { childList: true, subtree: true });
  }

  init();
})();
