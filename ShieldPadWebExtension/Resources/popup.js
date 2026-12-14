"use strict";

const api = typeof browser !== "undefined" ? browser : chrome;

const els = {
  siteHost: document.getElementById("siteHost"),
  statusBadge: document.getElementById("statusBadge"),
  pageCount: document.getElementById("pageCount"),
  totalCount: document.getElementById("totalCount"),
  togglePopups: document.getElementById("togglePopups"),
  toggleStrict: document.getElementById("toggleStrict"),
  toggleCosmetic: document.getElementById("toggleCosmetic"),
  toggleAnnoyances: document.getElementById("toggleAnnoyances"),
  zapBtn: document.getElementById("zapBtn"),
  pauseBtn: document.getElementById("pauseBtn"),
  clearZappedBtn: document.getElementById("clearZappedBtn")
};

let activeTabId = null;
let activeHost = "";

function renderState(state) {
  els.siteHost.textContent = activeHost || "Unsupported page";
  els.pageCount.textContent = String(state.tabBlocked || 0);
  els.totalCount.textContent = String(state.totalBlocked || 0);
  els.togglePopups.checked = state.blockPopups !== false;
  els.toggleStrict.checked = state.strictMode !== false;
  els.toggleCosmetic.checked = state.blockCosmetic !== false;
  els.toggleAnnoyances.checked = state.blockAnnoyances !== false;

  if (state.paused) {
    els.statusBadge.textContent = "Paused";
    els.statusBadge.className = "badge paused";
    els.pauseBtn.textContent = "Resume on This Site";
  } else {
    els.statusBadge.textContent = "Active";
    els.statusBadge.className = "badge active";
    els.pauseBtn.textContent = "Pause on This Site";
  }

  const zappedCount = state.zappedCount || 0;
  if (zappedCount > 0) {
    els.clearZappedBtn.classList.remove("hidden");
    els.clearZappedBtn.textContent = `Reset Zapped Elements (${zappedCount})`;
  } else {
    els.clearZappedBtn.classList.add("hidden");
  }

  const isWebPage = Boolean(activeHost);
  els.zapBtn.disabled = !isWebPage || state.paused;
  els.pauseBtn.disabled = !isWebPage;
}

async function refresh() {
  const tabs = await api.tabs.query({ active: true, currentWindow: true });
  const tab = tabs && tabs[0];
  if (tab) {
    activeTabId = tab.id;
    try {
      const parsed = new URL(tab.url || "");
      if (parsed.protocol === "http:" || parsed.protocol === "https:") {
        activeHost = parsed.hostname.replace(/^www\./i, "").toLowerCase();
      }
    } catch (_) {
      activeHost = "";
    }
  }

  const state = await api.runtime.sendMessage({
    type: "GET_POPUP_STATE",
    tabId: activeTabId,
    hostname: activeHost
  });
  if (state) renderState(state);
}

async function pushToggles() {
  await api.runtime.sendMessage({
    type: "UPDATE_TOGGLES",
    tabId: activeTabId,
    hostname: activeHost,
    blockPopups: els.togglePopups.checked,
    strictMode: els.toggleStrict.checked,
    blockCosmetic: els.toggleCosmetic.checked,
    blockAnnoyances: els.toggleAnnoyances.checked
  });
}

els.togglePopups.addEventListener("change", pushToggles);
els.toggleStrict.addEventListener("change", pushToggles);
els.toggleCosmetic.addEventListener("change", pushToggles);
els.toggleAnnoyances.addEventListener("change", pushToggles);

els.pauseBtn.addEventListener("click", async () => {
  if (!activeHost) return;
  await api.runtime.sendMessage({
    type: "TOGGLE_SITE_PAUSE",
    tabId: activeTabId,
    hostname: activeHost
  });
  await refresh();
  if (activeTabId != null) {
    api.tabs.reload(activeTabId).catch(() => {});
  }
});

els.zapBtn.addEventListener("click", async () => {
  if (activeTabId == null) return;
  try {
    await api.tabs.sendMessage(activeTabId, { type: "START_ZAPPER" });
    window.close();
  } catch (_) {
    // Page does not allow content script injection
  }
});

els.clearZappedBtn.addEventListener("click", async () => {
  if (!activeHost) return;
  await api.runtime.sendMessage({
    type: "CLEAR_ZAPPED_SELECTORS",
    tabId: activeTabId,
    hostname: activeHost
  });
  await refresh();
});

refresh();
