// ==========================================================================
// LiquiditySweep Paper Trading Desk - Application Controller (v2.4)
// ==========================================================================

let activeSymbol = "EURUSD";
let activeTF = "1M";
let searchQuery = "";
let candlestickChart = null;
let candleSeries = null;
let equityChart = null;
let equitySeries = null;
let balanceSeries = null;
let activePriceLines = [];
let zoneOverlay = null;
let symbolsList = [];
let symbolsCache = {};
let tradesCache = [];
let reportsCache = [];
let loadedCandles = [];
let layerVisibility = { asian: true, bullPoi: true, bearPoi: true, trades: true, midlines: true };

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

function formatShortTime(ts) {
  if (!ts || ts <= 0) return "-";
  const d = new Date(ts * 1000);
  const mm = String(d.getUTCMonth() + 1).padStart(2, "0");
  const dd = String(d.getUTCDate()).padStart(2, "0");
  const hh = String(d.getUTCHours()).padStart(2, "0");
  const min = String(d.getUTCMinutes()).padStart(2, "0");
  return `${mm}-${dd} ${hh}:${min}`;
}

function biasBadgeHtml(bias) {
  const label = formatBiasLabel(bias);
  if (label === "Bullish") return `<span class="badge badge-bull">Bullish</span>`;
  if (label === "Bearish") return `<span class="badge badge-bear">Bearish</span>`;
  return `<span class="badge badge-neutral">Neutral</span>`;
}

function targetBadgeHtml(targetStatus) {
  const lbl = targetStatus || "Open";
  if (lbl.includes("TP2") || lbl.includes("TP1")) return `<span class="badge badge-bull">${lbl}</span>`;
  if (lbl.includes("SL")) return `<span class="badge badge-bear">${lbl}</span>`;
  if (lbl === "Open") return `<span class="badge badge-amber">Open</span>`;
  return `<span class="badge badge-neutral">${lbl}</span>`;
}

function escapeHtml(str) {
  return String(str || "")
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;");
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

function getFilteredSymbols() {
  const q = searchQuery.trim().toUpperCase();
  if (!q) return symbolsList;
  return symbolsList.filter((s) => (
    s.symbol.toUpperCase().includes(q) ||
    formatBiasLabel(s.bias).toUpperCase().includes(q) ||
    formatStateLabel(s.state).toUpperCase().includes(q)
  ));
}

function renderRightSearchResults() {
  const box = document.getElementById("right-pair-results");
  const countEl = document.getElementById("right-search-count");
  if (!box) return;

  const filtered = getFilteredSymbols();
  if (countEl) countEl.textContent = `${filtered.length} / ${symbolsList.length}`;

  if (filtered.length === 0) {
    box.innerHTML = `<div class="empty-cell" style="padding:12px !important;">No matching pairs</div>`;
    return;
  }

  box.innerHTML = filtered.map((s) => {
    const isSel = s.symbol === activeSymbol;
    return `
      <button type="button" class="search-result-item ${isSel ? "selected" : ""}" data-symbol="${s.symbol}" role="option" aria-selected="${isSel}">
        <div class="sr-left">
          <span class="sr-sym">${s.symbol}</span>
          <span class="sr-state">${formatStateLabel(s.state)}</span>
        </div>
        <div class="sr-right">
          <span class="sr-poi">${s.zonesCount} POI</span>
          ${biasBadgeHtml(s.bias)}
        </div>
      </button>
    `;
  }).join("");

  box.querySelectorAll(".search-result-item").forEach((btn) => {
    btn.addEventListener("click", () => selectSymbol(btn.dataset.symbol));
  });
}

function renderWatchlistAndScanner() {
  const container = document.getElementById("symbols-universe-container");
  const activePairsTbody = document.getElementById("active-pairs-tbody");
  const filtered = getFilteredSymbols();

  if (container) {
    const countBadge = document.getElementById("allowed-symbols-count");
    if (countBadge) countBadge.textContent = `${symbolsList.length} pairs`;

    container.innerHTML = filtered.map((s) => {
      const isSelected = s.symbol === activeSymbol;
      const digits = getDigits(s.symbol);
      const hasAsian = s.asianHigh > 0 && s.asianLow > 0;
      const rangeStr = hasAsian
        ? `${s.asianLow.toFixed(digits)} - ${s.asianHigh.toFixed(digits)}`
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
  }

  if (activePairsTbody) {
    activePairsTbody.innerHTML = filtered.map((s) => {
      const digits = getDigits(s.symbol);
      const hasAsian = s.asianHigh > 0 && s.asianLow > 0;
      const mult = digits === 2 ? 100 : (digits === 3 ? 1000 : 10000);
      const pts = hasAsian ? Math.round(Math.abs(s.asianHigh - s.asianLow) * mult) : 0;
      const rangeCell = hasAsian ? `${s.asianLow.toFixed(digits)} - ${s.asianHigh.toFixed(digits)}` : "-";
      const label = formatBiasLabel(s.bias);
      const poiClass = label === "Bullish" ? "text-bull" : (label === "Bearish" ? "text-bear" : "");
      const stUpper = (s.state || "").toUpperCase();
      const poiSummary = stUpper.includes("DONE FOR DAY")
        ? "Cleared (Done)"
        : (s.zonesCount > 0 ? `${s.zonesCount} current POI` : "None mapped");

      return `
        <tr>
          <td><strong>${s.symbol}</strong></td>
          <td><span class="state-chip">${formatStateLabel(s.state)}</span></td>
          <td>${biasBadgeHtml(s.bias)}</td>
          <td class="num">${rangeCell}</td>
          <td class="num">${pts}</td>
          <td class="${poiClass}">${poiSummary}</td>
          <td class="num">${s.zonesCount}</td>
          <td><button class="view-chart-btn" type="button" onclick="selectSymbol('${s.symbol}')">Inspect</button></td>
        </tr>
      `;
    }).join("");
  }

  renderRightSearchResults();
}

async function loadSymbolsUniverse() {
  try {
    const res = await fetch("/api/symbols");
    if (!res.ok) return;
    const symbols = await res.json();
    if (!symbols || symbols.length === 0) return;

    symbolsList = symbols;
    symbolsCache = {};
    symbols.forEach((s) => { symbolsCache[s.symbol] = s; });

    updateActiveHeaderMeta(activeSymbol);
    renderWatchlistAndScanner();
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

  document.querySelectorAll(".symbol-card-item, .search-result-item").forEach((c) => {
    const sel = c.dataset.symbol === activeSymbol;
    c.classList.toggle("selected", sel);
    c.setAttribute("aria-selected", sel ? "true" : "false");
  });

  loadCandles().then(() => syncTradesToChart());
  loadZones();
}

async function loadCandles() {
  try {
    const res = await fetch(`/api/candles?symbol=${activeSymbol}&tf=${activeTF}&limit=120`);
    if (!res.ok) return;
    const data = await res.json();
    loadedCandles = Array.isArray(data) ? data : [];
    if (loadedCandles.length > 0 && candleSeries) {
      applySeriesPrecision(activeSymbol);
      candleSeries.setData(loadedCandles);
      candlestickChart.timeScale().fitContent();

      const latest = loadedCandles[loadedCandles.length - 1];
      const digits = getDigits(activeSymbol);
      document.getElementById("leg-open").textContent = latest.open.toFixed(digits);
      document.getElementById("leg-high").textContent = latest.high.toFixed(digits);
      document.getElementById("leg-low").textContent = latest.low.toFixed(digits);
      document.getElementById("leg-close").textContent = latest.close.toFixed(digits);

      const chg = ((latest.close - latest.open) / latest.open) * 100;
      const chgElem = document.getElementById("leg-change");
      chgElem.textContent = `${chg >= 0 ? "+" : ""}${chg.toFixed(2)}%`;
      chgElem.className = chg >= 0 ? "chg-val text-bull" : "chg-val text-bear";
      syncTradesToChart();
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
    asianEl.textContent = "-";
    poiEl.textContent = "-";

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
            title: z.poiKind ? `${z.timeframe || ""} ${z.poiKind}`.trim() : ""
          }));
        }
      }
    });

    if (asianHigh > 0 && asianLow > 0) {
      asianEl.textContent = `${asianLow.toFixed(digits)} - ${asianHigh.toFixed(digits)}`;
    }
    if (poiTop > 0 && poiBottom > 0) {
      const poiZone = zones.find((z) => z.type === "HTF_POI");
      const kindPrefix = poiZone && poiZone.poiKind ? `${poiZone.timeframe || ""} ${poiZone.poiKind} `.trim() + " " : "";
      poiEl.textContent = `${kindPrefix}${poiBottom.toFixed(digits)} - ${poiTop.toFixed(digits)}`;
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

function snapBarTime(ts) {
  if (!ts || !loadedCandles || loadedCandles.length === 0) return null;
  const minT = loadedCandles[0].time;
  const maxT = loadedCandles[loadedCandles.length - 1].time;
  if (ts < minT - 3600 || ts > maxT + 3600) return null;
  let best = loadedCandles[0].time;
  let bestDiff = Math.abs(best - ts);
  for (let i = 1; i < loadedCandles.length; i++) {
    const d = Math.abs(loadedCandles[i].time - ts);
    if (d < bestDiff) {
      bestDiff = d;
      best = loadedCandles[i].time;
    }
  }
  return best;
}

function syncTradesToChart() {
  const symTrades = tradesCache.filter((t) => t.symbol === activeSymbol);
  if (zoneOverlay) {
    zoneOverlay.setTrades(symTrades);
  }

  if (!candleSeries || typeof candleSeries.setMarkers !== "function") return;
  if (!layerVisibility.trades || symTrades.length === 0 || loadedCandles.length === 0) {
    candleSeries.setMarkers([]);
    return;
  }

  const digits = getDigits(activeSymbol);
  const markers = [];
  for (const t of symTrades) {
    const inTime = snapBarTime(t.entryTime || t.time);
    const isBuy = t.direction === "BUY";
    if (inTime !== null) {
      markers.push({
        time: inTime,
        position: isBuy ? "belowBar" : "aboveBar",
        color: CHART_THEME.accent,
        shape: isBuy ? "arrowUp" : "arrowDown",
        text: `${t.direction} @ ${Number(t.entry).toFixed(digits)}`
      });
    }
    if (t.status === "CLOSED" && t.exitTime) {
      const outTime = snapBarTime(t.exitTime);
      if (outTime !== null) {
        const win = (t.pnl || 0) >= 0;
        markers.push({
          time: outTime,
          position: isBuy ? "aboveBar" : "belowBar",
          color: win ? CHART_THEME.bull : CHART_THEME.bear,
          shape: "circle",
          text: `${t.targetStatus || "Exit"} ${win ? "+" : ""}$${Number(t.pnl).toFixed(2)}`
        });
      }
    }
  }
  markers.sort((a, b) => a.time - b.time);
  candleSeries.setMarkers(markers);
}

function renderTargetStatsBar(stats) {
  if (!stats) return;
  const setTxt = (id, val) => {
    const el = document.getElementById(id);
    if (el) el.textContent = val;
  };
  setTxt("tstat-total", stats.totalTrades ?? 0);
  setTxt("tstat-open", stats.openTrades ?? 0);
  setTxt("tstat-tp1", stats.tp1Hits ?? 0);
  setTxt("tstat-tp2", stats.tp2Hits ?? 0);
  setTxt("tstat-sl", stats.slHits ?? 0);
  setTxt("tstat-wr", `${Number(stats.winRate || 0).toFixed(1)}%`);
  const pnlEl = document.getElementById("tstat-pnl");
  if (pnlEl) {
    const np = Number(stats.netPnL || 0);
    pnlEl.textContent = `${np >= 0 ? "+" : ""}$${np.toFixed(2)}`;
    pnlEl.className = `tstat-val ${np >= 0 ? "text-bull" : "text-bear"}`;
  }
}

async function loadTrades() {
  try {
    const [resT, resS] = await Promise.all([fetch("/api/trades"), fetch("/api/trades/summary")]);
    if (resS.ok) {
      const stats = await resS.json();
      renderTargetStatsBar(stats);
    }
    if (!resT.ok) return;
    const trades = await resT.json();
    tradesCache = Array.isArray(trades) ? trades : [];
    syncTradesToChart();

    const tbody = document.getElementById("trades-tbody");
    const countBadge = document.getElementById("trade-count-badge");

    if (!trades || trades.length === 0) {
      tbody.innerHTML = `<tr><td colspan="11" class="empty-cell">No paper orders recorded yet. Waiting for Kill Zone setup.</td></tr>`;
      countBadge.textContent = "0";
      return;
    }

    countBadge.textContent = `${trades.length}`;
    tbody.innerHTML = trades.map((t) => {
      const digits = getDigits(t.symbol);
      const isBuy = t.direction === "BUY";
      const sideBadge = isBuy ? `<span class="badge badge-bull">Buy</span>` : `<span class="badge badge-bear">Sell</span>`;
      const pnlClass = t.pnl >= 0 ? "text-bull" : "text-bear";
      const exitStr = t.exitPrice > 0 ? t.exitPrice.toFixed(digits) : "-";
      const tpPair = `${t.tp1 ? t.tp1.toFixed(digits) : "-"} / ${t.tp2 ? t.tp2.toFixed(digits) : "-"}`;

      return `
        <tr>
          <td class="num">#${t.ticket}</td>
          <td><strong>${t.symbol}</strong></td>
          <td>${sideBadge}</td>
          <td class="num">${Number(t.volume).toFixed(2)}</td>
          <td class="num">${Number(t.entry).toFixed(digits)}<span class="sub-cell">${formatShortTime(t.entryTime || t.time)}</span></td>
          <td class="num">${exitStr}<span class="sub-cell">${t.exitTime ? formatShortTime(t.exitTime) : (t.status === "OPEN" ? "Active" : "-")}</span></td>
          <td class="num">${t.sl ? Number(t.sl).toFixed(digits) : "-"}</td>
          <td class="num">${tpPair}</td>
          <td>${targetBadgeHtml(t.targetStatus)}</td>
          <td class="num ${pnlClass}">${t.pnl >= 0 ? "+" : ""}$${Number(t.pnl).toFixed(2)}</td>
          <td>
            <button class="view-chart-btn" type="button" onclick="openTradeReport(${t.ticket})">Report</button>
            <button class="view-chart-btn" type="button" onclick="selectSymbol('${t.symbol}')">Chart</button>
          </td>
        </tr>
      `;
    }).join("");
  } catch (err) {
    console.error("Failed to load trades:", err);
  }
}

async function loadReports() {
  try {
    const res = await fetch("/api/reports");
    if (!res.ok) return;
    const reports = await res.json();
    reportsCache = Array.isArray(reports) ? reports : [];

    const badge = document.getElementById("reports-count-badge");
    if (badge) badge.textContent = `${reportsCache.length}`;

    const grid = document.getElementById("reports-grid");
    if (!grid) return;

    if (reportsCache.length === 0) {
      grid.innerHTML = `<div class="empty-cell">No trade reports generated yet. Reports auto-generate on every trade entry and exit.</div>`;
      return;
    }

    grid.innerHTML = reportsCache.map((r) => {
      const digits = getDigits(r.symbol);
      const pnlClass = r.pnl >= 0 ? "text-bull" : "text-bear";
      const confHtml = (r.confluences || []).slice(0, 5).map((c) => `
        <div class="report-conf-item">
          <span class="report-conf-k">${escapeHtml(c.name)}</span>
          <span class="report-conf-v">${escapeHtml(c.value)}</span>
        </div>
      `).join("");

      return `
        <article class="report-card">
          <img class="report-card-thumb" src="${r.imageUrl}" alt="Trade #${r.ticket} screenshot" loading="lazy" onclick="openTradeReport(${r.ticket})">
          <div class="report-card-body">
            <div class="report-card-head">
              <div>
                <strong>${r.symbol} ${r.direction}</strong>
                <span class="sub-cell">#${r.ticket} | In ${Number(r.entry).toFixed(digits)}</span>
              </div>
              <div style="text-align:right;">
                ${targetBadgeHtml(r.targetStatus)}
                <span class="sub-cell ${pnlClass}">${r.pnl >= 0 ? "+" : ""}$${Number(r.pnl).toFixed(2)}</span>
              </div>
            </div>
            <div class="report-confluences">${confHtml}</div>
            <div class="report-card-actions">
              <button class="view-chart-btn" type="button" onclick="openTradeReport(${r.ticket})">Full View</button>
              <a class="view-chart-btn" href="/api/reports/${r.ticket}/image" download="LiquiditySweep_${r.symbol}_${r.ticket}.png">Download PNG</a>
              <button class="view-chart-btn" type="button" onclick="sendReportPush(${r.ticket}, this)">Push Alert</button>
            </div>
          </div>
        </article>
      `;
    }).join("");
  } catch (err) {
    console.error("Failed to load reports:", err);
  }
}

window.openTradeReport = async function openTradeReport(ticket) {
  if (!reportsCache.length) await loadReports();
  const r = reportsCache.find((x) => Number(x.ticket) === Number(ticket));
  const modal = document.getElementById("report-modal");
  const body = document.getElementById("report-modal-body");
  if (!modal || !body) return;

  if (!r) {
    body.innerHTML = `<p class="empty-cell">Report for #${ticket} is not available yet.</p>`;
  } else {
    body.innerHTML = `
      <img class="modal-report-img" src="${r.imageUrl}" alt="Trade #${r.ticket} Chart Screenshot">
      <pre class="modal-report-text">${escapeHtml(r.textReport)}</pre>
      <div class="modal-actions" style="margin-top:12px;">
        <a class="btn-secondary" style="text-decoration:none;" href="/api/reports/${r.ticket}/image" download="LiquiditySweep_${r.symbol}_${r.ticket}.png">Download PNG</a>
        <button class="btn-primary" type="button" onclick="sendReportPush(${r.ticket}, this)">Send to Telegram / Discord</button>
      </div>
    `;
  }
  modal.hidden = false;
};

window.sendReportPush = async function sendReportPush(ticket, btnEl) {
  if (btnEl) {
    btnEl.disabled = true;
    btnEl.textContent = "Sending...";
  }
  try {
    const res = await fetch(`/api/reports/${ticket}/send`, { method: "POST" });
    const data = await res.json();
    if (res.ok && data.sent) {
      if (btnEl) btnEl.textContent = "Sent!";
    } else {
      if (btnEl) btnEl.textContent = "Configure Alerts";
      openAlertsModal(data.error || "Configure Telegram or Discord first.");
    }
  } catch (e) {
    if (btnEl) btnEl.textContent = "Failed";
  } finally {
    if (btnEl) {
      setTimeout(() => {
        btnEl.disabled = false;
        if (btnEl.textContent !== "Push Alert") btnEl.textContent = "Push Alert";
      }, 2500);
    }
  }
};

async function openAlertsModal(statusHint = "") {
  const modal = document.getElementById("alerts-modal");
  const statusEl = document.getElementById("alerts-form-status");
  if (!modal) return;
  try {
    const res = await fetch("/api/alerts/config");
    if (res.ok) {
      const cfg = await res.json();
      document.getElementById("cfg-enabled").checked = Boolean(cfg.enabled);
      document.getElementById("cfg-tg-token").value = cfg.telegramBotTokenMasked || "";
      document.getElementById("cfg-tg-chat").value = cfg.telegramChatId || "";
      document.getElementById("cfg-discord").value = cfg.discordWebhookMasked || "";
      document.getElementById("cfg-on-open").checked = Boolean(cfg.notifyOnOpen);
      document.getElementById("cfg-on-tp1").checked = Boolean(cfg.notifyOnTP1);
      document.getElementById("cfg-on-close").checked = Boolean(cfg.notifyOnClose);
      updateAlertsDot(cfg);
    }
  } catch (e) {}
  if (statusEl) statusEl.textContent = statusHint;
  modal.hidden = false;
}

function updateAlertsDot(cfg) {
  const dot = document.getElementById("alerts-dot");
  if (!dot) return;
  const active = Boolean(cfg && cfg.enabled && (cfg.telegramConfigured || cfg.discordConfigured));
  dot.classList.toggle("is-active", active);
}

function setupModalsAndForms() {
  const repModal = document.getElementById("report-modal");
  const altModal = document.getElementById("alerts-modal");

  document.getElementById("close-report-modal")?.addEventListener("click", () => { repModal.hidden = true; });
  document.getElementById("close-alerts-modal")?.addEventListener("click", () => { altModal.hidden = true; });

  [repModal, altModal].forEach((m) => {
    m?.addEventListener("click", (e) => {
      if (e.target === m) m.hidden = true;
    });
  });

  document.getElementById("open-alerts-btn")?.addEventListener("click", () => openAlertsModal());
  document.getElementById("configure-alerts-inline")?.addEventListener("click", () => openAlertsModal());

  document.getElementById("alerts-form")?.addEventListener("submit", async (e) => {
    e.preventDefault();
    const statusEl = document.getElementById("alerts-form-status");
    statusEl.textContent = "Saving...";
    const payload = {
      enabled: document.getElementById("cfg-enabled").checked,
      telegramBotToken: document.getElementById("cfg-tg-token").value.trim(),
      telegramChatId: document.getElementById("cfg-tg-chat").value.trim(),
      discordWebhookUrl: document.getElementById("cfg-discord").value.trim(),
      notifyOnOpen: document.getElementById("cfg-on-open").checked,
      notifyOnTP1: document.getElementById("cfg-on-tp1").checked,
      notifyOnClose: document.getElementById("cfg-on-close").checked,
    };
    const res = await fetch("/api/alerts/config", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(payload),
    });
    if (res.ok) {
      const data = await res.json();
      updateAlertsDot(data.config);
      statusEl.textContent = "Settings saved.";
    } else {
      statusEl.textContent = "Failed to save settings.";
    }
  });

  document.getElementById("test-alert-btn")?.addEventListener("click", async () => {
    const statusEl = document.getElementById("alerts-form-status");
    statusEl.textContent = "Sending test screenshot...";
    const res = await fetch("/api/alerts/test", { method: "POST" });
    const data = await res.json();
    if (res.ok && data.sent) {
      statusEl.textContent = "Test screenshot + confluence report sent!";
    } else {
      statusEl.textContent = data.error || JSON.stringify(data.channels || "Send failed");
    }
  });

  // Initial alerts status check
  fetch("/api/alerts/config").then((r) => (r.ok ? r.json() : null)).then((cfg) => {
    if (cfg) updateAlertsDot(cfg);
  }).catch(() => {});
}

function updateTelemetry(data) {
  if (!data) return;

  if (data.initialCapital !== undefined) {
    const capEl = document.getElementById("stat-initial-capital");
    if (capEl) capEl.textContent = `$${Number(data.initialCapital).toFixed(2)}`;
  }
  document.getElementById("stat-balance").textContent = `$${data.balance.toFixed(2)}`;
  document.getElementById("stat-equity").textContent = `$${data.equity.toFixed(2)}`;
  document.getElementById("stat-free-margin").textContent = `$${data.freeMargin.toFixed(2)}`;

  const mobEq = document.getElementById("mob-stat-equity");
  const mobPnl = document.getElementById("mob-stat-pnl");
  if (mobEq) mobEq.textContent = `$${data.equity.toFixed(2)}`;

  const floating = data.pnl;
  const floatElem = document.getElementById("stat-floating-pnl");
  floatElem.textContent = `${floating >= 0 ? "+" : ""}$${floating.toFixed(2)}`;
  floatElem.className = floating >= 0 ? "text-bull" : "text-bear";

  const netElem = document.getElementById("stat-net-pnl");
  netElem.textContent = `${data.netPnL >= 0 ? "+" : ""}$${data.netPnL.toFixed(2)}`;
  netElem.className = `metric-val ${data.netPnL >= 0 ? "text-bull" : "text-bear"}`;

  const totEl = document.getElementById("stat-total-pnl");
  const totVal = data.totalAccountPnL !== undefined ? Number(data.totalAccountPnL) : (data.netPnL + floating);
  if (totEl) {
    totEl.textContent = `${totVal >= 0 ? "+" : ""}$${totVal.toFixed(2)}`;
    totEl.className = `metric-val ${totVal >= 0 ? "text-bull" : "text-bear"}`;
  }

  if (mobPnl) {
    mobPnl.textContent = `${totVal >= 0 ? "+" : ""}$${totVal.toFixed(2)}`;
    mobPnl.className = totVal >= 0 ? "text-bull" : "text-bear";
  }

  document.getElementById("stat-win-rate").textContent = `${data.winRate.toFixed(1)}%`;
  document.getElementById("stat-open-trades").textContent = data.openTrades;
  document.getElementById("stat-closed-trades").textContent = data.closedTrades;

  if (data.targetStats) renderTargetStatsBar(data.targetStats);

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

function setupPairSearch() {
  const rightInput = document.getElementById("right-pair-search");
  const mobileInput = document.getElementById("mobile-pair-search");
  const clearBtn = document.getElementById("clear-pair-search");

  const applySearch = (val, sourceEl) => {
    searchQuery = val || "";
    if (rightInput && sourceEl !== rightInput) rightInput.value = searchQuery;
    if (mobileInput && sourceEl !== mobileInput) mobileInput.value = searchQuery;
    if (clearBtn) clearBtn.hidden = !searchQuery;
    renderWatchlistAndScanner();
  };

  [rightInput, mobileInput].forEach((inp) => {
    if (!inp) return;
    inp.addEventListener("input", () => applySearch(inp.value, inp));
    inp.addEventListener("keydown", (e) => {
      if (e.key === "Enter") {
        const matches = getFilteredSymbols();
        if (matches.length > 0) selectSymbol(matches[0].symbol);
      }
    });
  });

  clearBtn?.addEventListener("click", () => applySearch("", null));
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
      } else if (target === "reports") {
        loadReports();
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
      if (key === "trades") syncTradesToChart();
      else loadZones();
    });
  });

  document.getElementById("refresh-chart-btn")?.addEventListener("click", () => refreshAndResizeCharts());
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
  loadReports();
}

document.addEventListener("DOMContentLoaded", () => {
  initCharts();
  setupPairSearch();
  setupTimeframeControls();
  setupDockTabs();
  setupLayerToggles();
  setupModalsAndForms();
  loadSymbolsUniverse();
  loadCandles();
  loadZones();
  loadEquity();
  loadTrades();
  loadReports();
  setupWebSocket();

  setInterval(() => {
    loadCandles();
    loadTrades();
    loadEquity();
  }, 3000);

  setInterval(() => {
    loadSymbolsUniverse();
    loadZones();
    loadReports();
  }, 10000);
});
