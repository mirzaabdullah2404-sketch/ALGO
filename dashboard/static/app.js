// ==========================================================================
// LiquiditySweep Paper Trading Desk — Application Controller (v2.4)
// ==========================================================================

let activeSymbol = "EURUSD";
let activeTF = "1M";
let candlestickChart = null;
let candleSeries = null;
let equityChart = null;
let equitySeries = null;
let balanceSeries = null;
let activePriceLines = [];
let zoneOverlay = null;
let symbolsCache = {};
let tradesCache = [];
let layerVisibility = { asian: true, bullPoi: true, bearPoi: true, midlines: true };

const CHART_THEME = {
  surface: "#11161e",
  accent: "#2ab7a9",
  bull: "#2ecc8f",
  bear: "#e55353",
  text: "#eef2f6",
  muted: "#8794a6",
  grid: "rgba(135, 148, 166, 0.08)",
  border: "#242e3d"
};

function getDigits(sym) {
  if (!sym) return 5;
  if (sym.includes("XAU") || sym.includes("GOLD")) return 2;
  if (sym.includes("JPY")) return 3;
  return 5;
}

function formatBiasLabel(bias) {
  if (!bias) return "Neutral";
  const up = String(bias).toUpperCase();
  if (up === "NONE" || up === "NEUTRAL" || up === "(NULL)" || up === "NULL") return "Neutral";
  if (up.includes("BULL")) return "Bullish";
  if (up.includes("BEAR")) return "Bearish";
  return bias;
}

function formatStateLabel(state) {
  if (!state) return "Waiting";
  return state
    .replace(/^STATE_/, "")
    .toLowerCase()
    .replace(/_/g, " ")
    .replace(/\b\w/g, (c) => c.toUpperCase());
}

function biasBadgeHtml(bias) {
  const label = formatBiasLabel(bias);
  if (label === "Bullish") return `<span class="badge badge-bull">Bullish</span>`;
  if (label === "Bearish") return `<span class="badge badge-bear">Bearish</span>`;
  return `<span class="badge badge-neutral">Neutral</span>`;
}

// Initialize Lightweight Charts
function initCharts() {
  const candleContainer = document.getElementById("candlestick-chart-container");
  const equityContainer = document.getElementById("equity-chart-container");

  candlestickChart = LightweightCharts.createChart(candleContainer, {
    layout: {
      background: { type: "solid", color: CHART_THEME.surface },
      textColor: CHART_THEME.muted,
      fontFamily: '"IBM Plex Mono", monospace'
    },
    grid: {
      vertLines: { color: CHART_THEME.grid },
      horzLines: { color: CHART_THEME.grid }
    },
    crosshair: {
      vertLine: { color: "rgba(42, 183, 169, 0.45)", width: 1, style: 3 },
      horzLine: { color: "rgba(42, 183, 169, 0.45)", width: 1, style: 3 }
    },
    rightPriceScale: {
      borderColor: CHART_THEME.border,
      scaleMargins: { top: 0.1, bottom: 0.1 }
    },
    timeScale: {
      borderColor: CHART_THEME.border,
      timeVisible: true,
      secondsVisible: false
    }
  });

  candleSeries = candlestickChart.addCandlestickSeries({
    upColor: CHART_THEME.bull,
    downColor: CHART_THEME.bear,
    borderVisible: false,
    wickUpColor: CHART_THEME.bull,
    wickDownColor: CHART_THEME.bear
  });

  if (typeof window.ZoneOverlayPrimitive === "function" && typeof candleSeries.attachPrimitive === "function") {
    zoneOverlay = new window.ZoneOverlayPrimitive();
    candleSeries.attachPrimitive(zoneOverlay);
  }

  candlestickChart.subscribeCrosshairMove((param) => {
    if (!param || !param.time) return;
    const data = param.seriesData.get(candleSeries);
    if (!data) return;
    const digits = getDigits(activeSymbol);
    document.getElementById("leg-open").textContent = data.open.toFixed(digits);
    document.getElementById("leg-high").textContent = data.high.toFixed(digits);
    document.getElementById("leg-low").textContent = data.low.toFixed(digits);
    document.getElementById("leg-close").textContent = data.close.toFixed(digits);

    const chg = ((data.close - data.open) / data.open) * 100;
    const chgElem = document.getElementById("leg-change");
    chgElem.textContent = `${chg >= 0 ? "+" : ""}${chg.toFixed(2)}%`;
    chgElem.className = chg >= 0 ? "chg-val text-bull" : "chg-val text-bear";
  });

  equityChart = LightweightCharts.createChart(equityContainer, {
    layout: {
      background: { type: "solid", color: CHART_THEME.surface },
      textColor: CHART_THEME.muted,
      fontFamily: '"IBM Plex Mono", monospace'
    },
    grid: {
      vertLines: { color: CHART_THEME.grid },
      horzLines: { color: CHART_THEME.grid }
    },
    crosshair: {
      vertLine: { color: "rgba(42, 183, 169, 0.45)", width: 1, style: 3 },
      horzLine: { color: "rgba(42, 183, 169, 0.45)", width: 1, style: 3 }
    },
    rightPriceScale: { borderColor: CHART_THEME.border },
    timeScale: { borderColor: CHART_THEME.border, timeVisible: true, secondsVisible: false }
  });

  equitySeries = equityChart.addAreaSeries({
    topColor: "rgba(42, 183, 169, 0.28)",
    bottomColor: "rgba(42, 183, 169, 0.0)",
    lineColor: CHART_THEME.accent,
    lineWidth: 2
  });

  balanceSeries = equityChart.addLineSeries({
    color: CHART_THEME.muted,
    lineWidth: 1,
    lineStyle: 2
  });

  const resizeCharts = () => {
    if (candlestickChart && candleContainer && candleContainer.clientWidth > 0) {
      candlestickChart.applyOptions({
        width: candleContainer.clientWidth,
        height: candleContainer.clientHeight
      });
    }
    if (equityChart && equityContainer && equityContainer.clientWidth > 0) {
      equityChart.applyOptions({
        width: equityContainer.clientWidth,
        height: equityContainer.clientHeight
      });
    }
  };

  if (typeof ResizeObserver !== "undefined") {
    const ro = new ResizeObserver(resizeCharts);
    ro.observe(candleContainer);
    ro.observe(equityContainer);
  }
  window.addEventListener("resize", resizeCharts);
  setTimeout(resizeCharts, 80);
}

function updateActiveHeaderMeta(sym) {
  const biasEl = document.getElementById("current-active-bias");
  const stateEl = document.getElementById("chart-state-badge");
  const s = symbolsCache[sym];
  if (!s) return;

  const label = formatBiasLabel(s.bias);
  biasEl.textContent = label;
  biasEl.className = label === "Bullish"
    ? "badge badge-bull"
    : (label === "Bearish" ? "badge badge-bear" : "badge badge-neutral");

  stateEl.textContent = formatStateLabel(s.state);
}

// Render Watchlist & Scanner Table
async function loadSymbolsUniverse() {
  try {
    const res = await fetch("/api/symbols");
    if (!res.ok) return;
    const symbols = await res.json();

    const container = document.getElementById("symbols-universe-container");
    const activePairsTbody = document.getElementById("active-pairs-tbody");
    if (!container || !symbols || symbols.length === 0) return;

    symbolsCache = {};
    symbols.forEach((s) => { symbolsCache[s.symbol] = s; });

    const countBadge = document.getElementById("allowed-symbols-count");
    if (countBadge) countBadge.textContent = `${symbols.length} pairs`;

    updateActiveHeaderMeta(activeSymbol);

    // 1. Left Rail Watchlist
    container.innerHTML = symbols.map((s) => {
      const isSelected = s.symbol === activeSymbol;
      const digits = getDigits(s.symbol);
      const hasAsian = s.asianHigh > 0 && s.asianLow > 0;
      const rangeStr = hasAsian
        ? `${s.asianLow.toFixed(digits)} – ${s.asianHigh.toFixed(digits)}`
        : "Forming Asian";

      return `
        <button class="symbol-card-item ${isSelected ? "selected" : ""}" data-symbol="${s.symbol}" type="button" role="option" aria-selected="${isSelected}">
          <div class="wl-row-top">
            <span class="wl-symbol">${s.symbol}</span>
            ${biasBadgeHtml(s.bias)}
          </div>
          <div class="wl-row-mid">
            <span class="wl-range">${rangeStr}</span>
            <span class="wl-poi">${s.zonesCount} POI</span>
          </div>
        </button>
      `;
    }).join("");

    container.querySelectorAll(".symbol-card-item").forEach((card) => {
      card.addEventListener("click", () => selectSymbol(card.dataset.symbol));
    });

    // 2. Bottom Dock Scanner Table
    if (activePairsTbody) {
      activePairsTbody.innerHTML = symbols.map((s) => {
        const digits = getDigits(s.symbol);
        const hasAsian = s.asianHigh > 0 && s.asianLow > 0;
        const mult = digits === 2 ? 100 : (digits === 3 ? 1000 : 10000);
        const pts = hasAsian ? Math.round(Math.abs(s.asianHigh - s.asianLow) * mult) : 0;
        const rangeCell = hasAsian ? `${s.asianLow.toFixed(digits)} – ${s.asianHigh.toFixed(digits)}` : "—";
        const label = formatBiasLabel(s.bias);
        const poiClass = label === "Bullish" ? "text-bull" : (label === "Bearish" ? "text-bear" : "");

        return `
          <tr>
            <td><strong>${s.symbol}</strong></td>
            <td><span class="state-chip">${formatStateLabel(s.state)}</span></td>
            <td>${biasBadgeHtml(s.bias)}</td>
            <td class="num">${rangeCell}</td>
            <td class="num">${pts}</td>
            <td class="${poiClass}">${s.zonesCount > 0 ? `${s.zonesCount} active outside Asian` : "None mapped"}</td>
            <td class="num">${s.zonesCount}</td>
            <td><button class="view-chart-btn" type="button" onclick="selectSymbol('${s.symbol}')">Inspect</button></td>
          </tr>
        `;
      }).join("");
    }
  } catch (err) {
    console.error("Failed to load symbols universe:", err);
  }
}

function applySeriesPrecision(sym) {
  if (!candleSeries) return;
  const digits = getDigits(sym);
  const minMove = Number((1 / Math.pow(10, digits)).toFixed(digits));
  candleSeries.applyOptions({
    priceFormat: { type: "price", precision: digits, minMove }
  });
}

function selectSymbol(sym) {
  if (!sym) return;
  activeSymbol = sym;
  document.getElementById("current-active-symbol").textContent = activeSymbol;
  applySeriesPrecision(activeSymbol);
  updateActiveHeaderMeta(activeSymbol);

  document.querySelectorAll(".symbol-card-item").forEach((c) => {
    const sel = c.dataset.symbol === activeSymbol;
    c.classList.toggle("selected", sel);
    c.setAttribute("aria-selected", sel ? "true" : "false");
  });

  loadCandles();
  loadZones();
  syncTradesToOverlay();
}

async function loadCandles() {
  try {
    const res = await fetch(`/api/candles?symbol=${activeSymbol}&tf=${activeTF}&limit=120`);
    if (!res.ok) return;
    const data = await res.json();
    if (data && data.length > 0 && candleSeries) {
      applySeriesPrecision(activeSymbol);
      candleSeries.setData(data);
      candlestickChart.timeScale().fitContent();

      const latest = data[data.length - 1];
      const digits = getDigits(activeSymbol);
      document.getElementById("leg-open").textContent = latest.open.toFixed(digits);
      document.getElementById("leg-high").textContent = latest.high.toFixed(digits);
      document.getElementById("leg-low").textContent = latest.low.toFixed(digits);
      document.getElementById("leg-close").textContent = latest.close.toFixed(digits);

      const chg = ((latest.close - latest.open) / latest.open) * 100;
      const chgElem = document.getElementById("leg-change");
      chgElem.textContent = `${chg >= 0 ? "+" : ""}${chg.toFixed(2)}%`;
      chgElem.className = chg >= 0 ? "chg-val text-bull" : "chg-val text-bear";
    }
  } catch (err) {
    console.error("Failed to load candles:", err);
  }
}

async function loadZones() {
  try {
    const res = await fetch(`/api/zones?symbol=${activeSymbol}`);
    if (!res.ok) return;
    const zones = await res.json();

    if (candleSeries && activePriceLines.length > 0) {
      activePriceLines.forEach((line) => {
        try { candleSeries.removePriceLine(line); } catch (e) {}
      });
      activePriceLines = [];
    }

    const asianEl = document.getElementById("sub-asian-range");
    const poiEl = document.getElementById("sub-poi-range");
    asianEl.textContent = "—";
    poiEl.textContent = "—";

    const digits = getDigits(activeSymbol);

    if (zoneOverlay) {
      zoneOverlay.setZones(zones || [], digits);
    }

    if (!zones || zones.length === 0) return;

    let asianHigh = 0, asianLow = 0, poiTop = 0, poiBottom = 0;

    zones.forEach((z) => {
      if (z.type === "ASIAN_RANGE") {
        asianHigh = z.top;
        asianLow = z.bottom;
        if (layerVisibility.asian) {
          activePriceLines.push(candleSeries.createPriceLine({
            price: z.top,
            color: "rgba(42, 183, 169, 0.35)",
            lineWidth: 1,
            lineStyle: 2,
            lineVisible: !zoneOverlay,
            axisLabelVisible: true,
            title: ""
          }));
          activePriceLines.push(candleSeries.createPriceLine({
            price: z.bottom,
            color: "rgba(42, 183, 169, 0.35)",
            lineWidth: 1,
            lineStyle: 2,
            lineVisible: !zoneOverlay,
            axisLabelVisible: true,
            title: ""
          }));
        }
      } else if (z.type === "HTF_POI") {
        poiTop = z.top;
        poiBottom = z.bottom;
        const isBull = z.direction > 0;
        const visible = isBull ? layerVisibility.bullPoi : layerVisibility.bearPoi;
        if (visible) {
          const color = isBull ? CHART_THEME.bull : CHART_THEME.bear;
          const entryEdge = isBull ? z.top : z.bottom;
          activePriceLines.push(candleSeries.createPriceLine({
            price: entryEdge,
            color,
            lineWidth: 1,
            lineStyle: 0,
            lineVisible: !zoneOverlay,
            axisLabelVisible: true,
            title: z.poiKind ? `${z.poiKind} ${z.timeframe || ""}`.trim() : ""
          }));
        }
      }
    });

    if (asianHigh > 0 && asianLow > 0) {
      asianEl.textContent = `${asianLow.toFixed(digits)} – ${asianHigh.toFixed(digits)}`;
    }
    if (poiTop > 0 && poiBottom > 0) {
      const poiZone = zones.find((z) => z.type === "HTF_POI");
      const kindPrefix = poiZone && poiZone.poiKind ? `${poiZone.poiKind} ` : "";
      poiEl.textContent = `${kindPrefix}${poiBottom.toFixed(digits)} – ${poiTop.toFixed(digits)}`;
    }
  } catch (err) {
    console.error("Failed to load zones:", err);
  }
}

async function loadEquity() {
  try {
    const res = await fetch("/api/equity?limit=150");
    if (!res.ok) return;
    const data = await res.json();
    if (data && data.length > 0) {
      equitySeries.setData(data.map((d) => ({ time: d.time, value: d.equity })));
      balanceSeries.setData(data.map((d) => ({ time: d.time, value: d.balance })));
      equityChart.timeScale().fitContent();

      const last = data[data.length - 1];
      document.getElementById("leg-equity").textContent = `$${last.equity.toFixed(2)}`;
      document.getElementById("leg-balance").textContent = `$${last.balance.toFixed(2)}`;
    }
  } catch (err) {
    console.error("Failed to load equity:", err);
  }
}

function syncTradesToOverlay() {
  if (!zoneOverlay) return;
  const activeTrades = tradesCache.filter((t) => t.symbol === activeSymbol && t.status === "OPEN");
  zoneOverlay.setTrades(activeTrades);
}

async function loadTrades() {
  try {
    const res = await fetch("/api/trades");
    if (!res.ok) return;
    const trades = await res.json();
    tradesCache = Array.isArray(trades) ? trades : [];
    syncTradesToOverlay();
    const tbody = document.getElementById("trades-tbody");
    const countBadge = document.getElementById("trade-count-badge");

    if (!trades || trades.length === 0) {
      tbody.innerHTML = `<tr><td colspan="9" class="empty-cell">No paper orders in the current session. Waiting for Kill Zone setup.</td></tr>`;
      countBadge.textContent = "0";
      return;
    }

    countBadge.textContent = `${trades.length}`;
    tbody.innerHTML = trades.map((t) => {
      const digits = getDigits(t.symbol);
      const isBuy = t.direction === "BUY";
      const sideBadge = isBuy ? `<span class="badge badge-bull">Buy</span>` : `<span class="badge badge-bear">Sell</span>`;
      const pnlClass = t.pnl >= 0 ? "text-bull" : "text-bear";
      const statusBadge = t.status === "OPEN" ? `<span class="badge badge-bull">Open</span>` : `<span class="badge badge-neutral">Closed</span>`;

      return `
        <tr>
          <td class="num">#${t.ticket}</td>
          <td><strong>${t.symbol}</strong></td>
          <td>${sideBadge}</td>
          <td class="num">${t.volume.toFixed(2)}</td>
          <td class="num">${t.entry.toFixed(digits)}</td>
          <td class="num">${t.sl ? t.sl.toFixed(digits) : "—"}</td>
          <td class="num">${t.tp1 ? t.tp1.toFixed(digits) : "—"}</td>
          <td class="num ${pnlClass}">${t.pnl >= 0 ? "+" : ""}$${t.pnl.toFixed(2)}</td>
          <td>${statusBadge}</td>
        </tr>
      `;
    }).join("");
  } catch (err) {
    console.error("Failed to load trades:", err);
  }
}

function updateTelemetry(data) {
  if (!data) return;

  document.getElementById("stat-balance").textContent = `$${data.balance.toFixed(2)}`;
  document.getElementById("stat-equity").textContent = `$${data.equity.toFixed(2)}`;
  document.getElementById("stat-free-margin").textContent = `$${data.freeMargin.toFixed(2)}`;

  const floating = data.pnl;
  const floatElem = document.getElementById("stat-floating-pnl");
  floatElem.textContent = `${floating >= 0 ? "+" : ""}$${floating.toFixed(2)}`;
  floatElem.className = floating >= 0 ? "text-bull" : "text-bear";

  const netElem = document.getElementById("stat-net-pnl");
  netElem.textContent = `${data.netPnL >= 0 ? "+" : ""}$${data.netPnL.toFixed(2)}`;
  netElem.className = `metric-val ${data.netPnL >= 0 ? "text-bull" : "text-bear"}`;

  document.getElementById("stat-win-rate").textContent = `${data.winRate.toFixed(1)}%`;
  document.getElementById("stat-open-trades").textContent = data.openTrades;
  document.getElementById("stat-closed-trades").textContent = data.closedTrades;

  if (data.sessions) {
    document.getElementById("utc-clock").textContent = data.sessions.currentTimeUTC;
    document.getElementById("nav-session-label").textContent = data.sessions.activeSessionName;

    const toggle = (id, active) => {
      const el = document.getElementById(id);
      if (el) el.classList.toggle("is-active", Boolean(active));
    };
    toggle("sess-asian", data.sessions.asianRange && data.sessions.asianRange.active);
    toggle("sess-london", data.sessions.londonOpen && data.sessions.londonOpen.active);
    toggle("sess-nyam", data.sessions.nyAM && data.sessions.nyAM.active);
    toggle("sess-nypm", data.sessions.nyPM && data.sessions.nyPM.active);
  }
}

function setupWebSocket() {
  const protocol = window.location.protocol === "https:" ? "wss:" : "ws:";
  const wsUrl = `${protocol}//${window.location.host}/ws`;
  const socket = new WebSocket(wsUrl);
  const statusBadge = document.getElementById("connection-status");

  socket.onopen = () => {
    statusBadge.textContent = "Connected";
    statusBadge.className = "status-pill status-live";
  };

  socket.onmessage = (event) => {
    try {
      const msg = JSON.parse(event.data);
      if (msg.type === "telemetry") updateTelemetry(msg.data);
    } catch (e) {
      console.error("WS parse error", e);
    }
  };

  socket.onclose = () => {
    statusBadge.textContent = "Reconnecting";
    statusBadge.className = "status-pill status-offline";
    setTimeout(setupWebSocket, 2000);
  };

  socket.onerror = () => socket.close();
}

function setupTimeframeControls() {
  document.querySelectorAll(".tf-btn").forEach((btn) => {
    btn.addEventListener("click", () => {
      document.querySelectorAll(".tf-btn").forEach((b) => b.classList.remove("active"));
      btn.classList.add("active");
      activeTF = btn.dataset.tf;
      loadCandles();
    });
  });
}

function setupDockTabs() {
  document.querySelectorAll(".dock-tab").forEach((tab) => {
    tab.addEventListener("click", () => {
      const target = tab.dataset.tab;
      document.querySelectorAll(".dock-tab").forEach((t) => {
        const active = t === tab;
        t.classList.toggle("active", active);
        t.setAttribute("aria-selected", active ? "true" : "false");
      });
      document.querySelectorAll(".dock-pane").forEach((pane) => {
        pane.classList.toggle("active", pane.id === `pane-${target}`);
      });
      if (target === "equity" && equityChart) {
        const c = document.getElementById("equity-chart-container");
        if (c && c.clientWidth > 0) {
          equityChart.applyOptions({ width: c.clientWidth, height: c.clientHeight });
          equityChart.timeScale().fitContent();
        }
      }
    });
  });
}

setInterval(() => {
  const now = new Date();
  document.getElementById("utc-clock").textContent = now.toISOString().substring(11, 19) + " UTC";
}, 1000);

function setupLayerToggles() {
  document.querySelectorAll(".legend-toggle").forEach((btn) => {
    btn.addEventListener("click", () => {
      const key = btn.dataset.layer;
      if (!key || !(key in layerVisibility)) return;
      layerVisibility[key] = !layerVisibility[key];
      btn.classList.toggle("is-on", layerVisibility[key]);
      btn.setAttribute("aria-pressed", layerVisibility[key] ? "true" : "false");
      if (zoneOverlay) {
        zoneOverlay.setVisibility({ [key]: layerVisibility[key] });
      }
      loadZones();
    });
  });

  const refreshBtn = document.getElementById("refresh-chart-btn");
  if (refreshBtn) {
    refreshBtn.addEventListener("click", () => refreshAndResizeCharts());
  }
}

function refreshAndResizeCharts() {
  const candleContainer = document.getElementById("candlestick-chart-container");
  const equityContainer = document.getElementById("equity-chart-container");

  if (candlestickChart && candleContainer && candleContainer.clientWidth > 0) {
    candlestickChart.applyOptions({
      width: candleContainer.clientWidth,
      height: candleContainer.clientHeight
    });
    candlestickChart.priceScale("right").applyOptions({ autoScale: true });
    candlestickChart.timeScale().fitContent();
  }

  if (equityChart && equityContainer && equityContainer.clientWidth > 0) {
    equityChart.applyOptions({
      width: equityContainer.clientWidth,
      height: equityContainer.clientHeight
    });
    equityChart.priceScale("right").applyOptions({ autoScale: true });
    equityChart.timeScale().fitContent();
  }

  loadSymbolsUniverse();
  loadCandles();
  loadZones();
  loadEquity();
  loadTrades();
}

document.addEventListener("DOMContentLoaded", () => {
  initCharts();
  setupTimeframeControls();
  setupDockTabs();
  setupLayerToggles();
  loadSymbolsUniverse();
  loadCandles();
  loadZones();
  loadEquity();
  loadTrades();
  setupWebSocket();

  setInterval(() => {
    loadCandles();
    loadTrades();
    loadEquity();
  }, 3000);

  setInterval(() => {
    loadSymbolsUniverse();
    loadZones();
  }, 10000);
});
