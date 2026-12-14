"use strict";

const api = typeof browser !== "undefined" ? browser : chrome;

const DEFAULT_STATE = {
  blockPopups: true,
  strictMode: true,
  blockCosmetic: true,
  blockAnnoyances: true,
  allowlistedDomains: [],
  zappedByHost: {},
  totalBlocked: 0
};

const tabCounts = new Map();

function normalizeHost(raw) {
  return String(raw || "")
    .trim()
    .toLowerCase()
    .replace(/^www\./, "");
}

async function loadState() {
  const stored = await api.storage.local.get(DEFAULT_STATE);
  return {
    ...DEFAULT_STATE,
    ...stored,
    allowlistedDomains: Array.isArray(stored.allowlistedDomains) ? stored.allowlistedDomains : [],
    zappedByHost: stored.zappedByHost && typeof stored.zappedByHost === "object" ? stored.zappedByHost : {}
  };
}

async function saveState(partial) {
  await api.storage.local.set(partial);
}

async function syncFromNativeApp() {
  try {
    const res = await api.runtime.sendNativeMessage("com.shieldpad.app", { action: "getSettings" });
    if (!res || !res.settings) return;
    const s = res.settings;
    const current = await loadState();
    const mergedAllowlist = Array.from(
      new Set([...(current.allowlistedDomains || []), ...(s.allowlistedDomains || [])])
    );
    await saveState({
      blockPopups: typeof s.blockPopupsAndRedirects === "boolean" ? s.blockPopupsAndRedirects : current.blockPopups,
      blockCosmetic: typeof s.blockCosmeticOverlays === "boolean" ? s.blockCosmeticOverlays : current.blockCosmetic,
      blockAnnoyances:
        typeof s.blockAnnoyancesAndCookieNags === "boolean" ? s.blockAnnoyancesAndCookieNags : current.blockAnnoyances,
      allowlistedDomains: mergedAllowlist
    });
  } catch (_) {
    // Native messaging is optional (e.g. when App Groups are unavailable on sideloaded builds).
  }
}

function updateBadge(tabId, count, paused) {
  if (typeof tabId !== "number" || tabId < 0) return;
  try {
    if (paused) {
      api.action.setBadgeText({ tabId, text: "OFF" });
      api.action.setBadgeBackgroundColor({ tabId, color: "#6B7280" });
    } else {
      const label = count > 0 ? (count > 99 ? "99+" : String(count)) : "";
      api.action.setBadgeText({ tabId, text: label });
      api.action.setBadgeBackgroundColor({ tabId, color: "#257DF5" });
    }
  } catch (_) {
    // Badge APIs vary subtly across Safari versions
  }
}

async function broadcastTabConfig(tabId, hostname, state) {
  const host = normalizeHost(hostname);
  const paused = state.allowlistedDomains.includes(host);
  updateBadge(tabId, tabCounts.get(tabId) || 0, paused);
  try {
    await api.tabs.sendMessage(tabId, {
      type: "CONFIG_UPDATED",
      config: {
        enabledOnSite: !paused,
        blockPopups: state.blockPopups,
        strictMode: state.strictMode,
        blockCosmetic: state.blockCosmetic,
        blockAnnoyances: state.blockAnnoyances,
        zappedSelectors: state.zappedByHost[host] || []
      }
    });
  } catch (_) {
    // Tab may not have a content script
  }
}

api.tabs.onRemoved.addListener((tabId) => {
  tabCounts.delete(tabId);
});

api.tabs.onUpdated.addListener((tabId, changeInfo) => {
  if (changeInfo.status === "loading") {
    tabCounts.set(tabId, 0);
    updateBadge(tabId, 0, false);
  }
});

api.runtime.onInstalled.addListener(() => {
  syncFromNativeApp();
});

api.runtime.onMessage.addListener((message, sender, sendResponse) => {
  (async () => {
    const state = await loadState();

    switch (message?.type) {
      case "GET_SITE_CONFIG": {
        const host = normalizeHost(message.hostname);
        const paused = state.allowlistedDomains.includes(host);
        if (sender?.tab?.id != null) {
          updateBadge(sender.tab.id, tabCounts.get(sender.tab.id) || 0, paused);
        }
        sendResponse({
          enabledOnSite: !paused,
          blockPopups: state.blockPopups,
          strictMode: state.strictMode,
          blockCosmetic: state.blockCosmetic,
          blockAnnoyances: state.blockAnnoyances,
          zappedSelectors: state.zappedByHost[host] || []
        });
        return;
      }

      case "INCREMENT_BLOCKED": {
        const delta = Math.max(1, Number(message.count) || 1);
        const tabId = sender?.tab?.id;
        if (typeof tabId === "number") {
          const next = (tabCounts.get(tabId) || 0) + delta;
          tabCounts.set(tabId, next);
          updateBadge(tabId, next, false);
        }
        const totalBlocked = (state.totalBlocked || 0) + delta;
        await saveState({ totalBlocked });
        api.runtime
          .sendNativeMessage("com.shieldpad.app", { action: "reportBlocked", count: delta })
          .catch(() => {});
        sendResponse({ ok: true, totalBlocked });
        return;
      }

      case "GET_POPUP_STATE": {
        const host = normalizeHost(message.hostname);
        const tabId = message.tabId;
        const paused = host ? state.allowlistedDomains.includes(host) : false;
        sendResponse({
          hostname: host,
          paused,
          blockPopups: state.blockPopups,
          strictMode: state.strictMode,
          blockCosmetic: state.blockCosmetic,
          blockAnnoyances: state.blockAnnoyances,
          tabBlocked: typeof tabId === "number" ? tabCounts.get(tabId) || 0 : 0,
          totalBlocked: state.totalBlocked || 0,
          zappedCount: (state.zappedByHost[host] || []).length
        });
        return;
      }

      case "TOGGLE_SITE_PAUSE": {
        const host = normalizeHost(message.hostname);
        if (!host) {
          sendResponse({ ok: false });
          return;
        }
        const list = new Set(state.allowlistedDomains);
        if (list.has(host)) {
          list.delete(host);
        } else {
          list.add(host);
        }
        const nextAllowlist = Array.from(list);
        await saveState({ allowlistedDomains: nextAllowlist });
        const nextState = { ...state, allowlistedDomains: nextAllowlist };

        if (typeof message.tabId === "number") {
          await broadcastTabConfig(message.tabId, host, nextState);
        }
        api.runtime
          .sendNativeMessage("com.shieldpad.app", { action: "toggleAllowlist", domain: host })
          .catch(() => {});
        sendResponse({ ok: true, paused: nextAllowlist.includes(host) });
        return;
      }

      case "UPDATE_TOGGLES": {
        const updated = {
          blockPopups: typeof message.blockPopups === "boolean" ? message.blockPopups : state.blockPopups,
          strictMode: typeof message.strictMode === "boolean" ? message.strictMode : state.strictMode,
          blockCosmetic: typeof message.blockCosmetic === "boolean" ? message.blockCosmetic : state.blockCosmetic,
          blockAnnoyances:
            typeof message.blockAnnoyances === "boolean" ? message.blockAnnoyances : state.blockAnnoyances
        };
        await saveState(updated);
        const nextState = { ...state, ...updated };
        if (typeof message.tabId === "number" && message.hostname) {
          await broadcastTabConfig(message.tabId, message.hostname, nextState);
        }
        api.runtime
          .sendNativeMessage("com.shieldpad.app", {
            action: "updateToggles",
            blockPopupsAndRedirects: updated.blockPopups,
            blockCosmeticOverlays: updated.blockCosmetic,
            blockAnnoyancesAndCookieNags: updated.blockAnnoyances
          })
          .catch(() => {});
        sendResponse({ ok: true });
        return;
      }

      case "ADD_ZAPPED_SELECTOR": {
        const host = normalizeHost(message.hostname);
        const selector = String(message.selector || "").trim();
        if (!host || !selector) {
          sendResponse({ ok: false });
          return;
        }
        const zappedByHost = { ...state.zappedByHost };
        const currentList = Array.isArray(zappedByHost[host]) ? zappedByHost[host] : [];
        if (!currentList.includes(selector)) {
          zappedByHost[host] = [...currentList, selector];
          await saveState({ zappedByHost });
        }
        sendResponse({ ok: true, count: zappedByHost[host].length });
        return;
      }

      case "CLEAR_ZAPPED_SELECTORS": {
        const host = normalizeHost(message.hostname);
        const zappedByHost = { ...state.zappedByHost };
        delete zappedByHost[host];
        await saveState({ zappedByHost });
        if (typeof message.tabId === "number" && host) {
          await broadcastTabConfig(message.tabId, host, { ...state, zappedByHost });
        }
        sendResponse({ ok: true });
        return;
      }

      default:
        sendResponse({ ok: false });
    }
  })();

  return true;
});
