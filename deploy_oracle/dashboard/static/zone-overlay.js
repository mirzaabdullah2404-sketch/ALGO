// ==========================================================================
// TradingView-Style Shaded Zone, POI & Trade Entry/Exit Overlay
// Two-pass PaneViews for Lightweight Charts v4.1:
//   - "bottom": current POIs, Asian range, R:R zones, Entry->Exit connectors
//   - "top":    non-overlapping tags, trade entry/exit nodes & badges
// ==========================================================================

function createOverlayHelpers(source, scope) {
  const ctx = scope.context;
  const hRatio = scope.horizontalPixelRatio;
  const vRatio = scope.verticalPixelRatio;
  const width = scope.bitmapSize.width;
  const height = scope.bitmapSize.height;
  const chart = source._chart;
  const series = source._series;
  const timeScale = chart.timeScale();

  const toX = (ts) => {
    if (!ts || ts <= 0) return null;
    const coord = timeScale.timeToCoordinate(ts);
    return coord === null ? null : Math.round(coord * hRatio);
  };

  const toY = (price) => {
    if (price === null || price === undefined || price <= 0) return null;
    const coord = series.priceToCoordinate(price);
    return coord === null ? null : Math.round(coord * vRatio);
  };

  const rectsOverlap = (a, b, pad = 2) => !(
    a.rx + a.boxW + pad <= b.rx ||
    b.rx + b.boxW + pad <= a.rx ||
    a.ry + a.boxH + pad <= b.ry ||
    b.ry + b.boxH + pad <= a.ry
  );

  const drawTag = (text, x, y, bgColor, textColor, alignRight = false, borderColor = null, occupied = null) => {
    ctx.save();
    const fontSize = Math.max(10, Math.round(10 * vRatio));
    ctx.font = `500 ${fontSize}px "IBM Plex Mono", monospace`;
    const padX = Math.round(6 * hRatio);
    const padY = Math.round(3 * vRatio);
    const metrics = ctx.measureText(text);
    const boxW = Math.ceil(metrics.width) + padX * 2;
    const boxH = fontSize + padY * 2;
    const rx = alignRight
      ? Math.max(4 * hRatio, x - boxW)
      : Math.max(4 * hRatio, Math.min(width - boxW - 4 * hRatio, x));
    let ry = Math.max(3 * vRatio, Math.min(height - boxH - 3 * vRatio, y));

    if (Array.isArray(occupied)) {
      let attempts = 0;
      while (attempts < 6) {
        const candidate = { rx, ry, boxW, boxH };
        const hit = occupied.some((o) => rectsOverlap(candidate, o, Math.round(2 * vRatio)));
        if (!hit) break;
        const step = boxH + Math.round(3 * vRatio);
        ry = (ry + step <= height - boxH - 3 * vRatio) ? ry + step : Math.max(3 * vRatio, ry - step);
        attempts++;
      }
    }

    ctx.fillStyle = bgColor;
    ctx.beginPath();
    const r = Math.round(3 * hRatio);
    if (ctx.roundRect) {
      ctx.roundRect(rx, ry, boxW, boxH, r);
    } else {
      ctx.rect(rx, ry, boxW, boxH);
    }
    ctx.fill();

    if (borderColor) {
      ctx.strokeStyle = borderColor;
      ctx.lineWidth = Math.max(1, Math.round(1 * vRatio));
      ctx.stroke();
    }

    ctx.fillStyle = textColor;
    ctx.textBaseline = "middle";
    ctx.fillText(text, rx + padX, ry + boxH / 2 + 0.5);
    ctx.restore();

    const placed = { rx, ry, boxW, boxH };
    if (Array.isArray(occupied)) occupied.push(placed);
    return placed;
  };

  return { ctx, hRatio, vRatio, width, height, toX, toY, drawTag };
}

function computeZoneBounds(z, width, hRatio, vRatio, toX, toY) {
  const isAsian = z.type === "ASIAN_RANGE";
  const isFib = z.type === "FIB_OTE";
  const yTop = toY(z.top);
  const yBot = toY(z.bottom);
  if (yTop === null || yBot === null) return null;

  const rectTop = Math.min(yTop, yBot);
  const rectH = Math.max(2 * vRatio, Math.abs(yBot - yTop));

  const xOrig = toX(z.startTime);
  const compactBandW = Math.round(115 * hRatio);

  let x1, x2;
  if (isAsian) {
    x1 = xOrig !== null ? Math.max(0, xOrig) : 0;
    const xEnd = z.endTime ? toX(z.endTime) : null;
    x2 = (xEnd !== null && xEnd > x1 + 6 * hRatio) ? Math.min(width, xEnd) : width;
  } else if (xOrig !== null) {
    // Origin candle is visible on this timeframe: draw sleek compact origin box
    x1 = Math.max(0, Math.min(width - 14 * hRatio, xOrig));
    const endCoord = z.endTime ? toX(z.endTime) : null;
    x2 = (endCoord !== null && endCoord > x1 + 6 * hRatio)
      ? Math.min(width, endCoord, x1 + compactBandW)
      : Math.min(width, x1 + compactBandW);
  } else {
    // HTF origin predates visible LTF window: render clean right-side active band
    x2 = width - Math.round(6 * hRatio);
    x1 = Math.max(0, x2 - Math.round(136 * hRatio));
  }

  return {
    isAsian,
    isFib,
    isRightBand: !isAsian && xOrig === null,
    rectTop,
    rectH,
    x1,
    x2,
    rectW: Math.max(16 * hRatio, x2 - x1),
  };
}

class ZoneBottomRenderer {
  constructor(source) {
    this._source = source;
  }

  draw(target) {
    target.useBitmapCoordinateSpace((scope) => {
      if (!this._source._chart || !this._source._series) return;
      const { ctx, hRatio, vRatio, width, toX, toY } = createOverlayHelpers(this._source, scope);
      const vis = this._source._visibility;
      const zones = this._source._zones || [];
      const trades = this._source._trades || [];
      const annotations = this._source._annotations || [];

      ctx.save();

      // 1. Zones (Asian Range + Current Active POIs only)
      for (const z of zones) {
        const isAsian = z.type === "ASIAN_RANGE";
        const isFib = z.type === "FIB_OTE";
        const isBull = !isAsian && !isFib && z.direction >= 0;
        const isBear = !isAsian && !isFib && z.direction < 0;

        if (isAsian && !vis.asian) continue;
        if (isBull && !vis.bullPoi) continue;
        if (isBear && !vis.bearPoi) continue;

        const b = computeZoneBounds(z, width, hRatio, vRatio, toX, toY);
        if (!b) continue;

        let fillCol = "rgba(42, 183, 169, 0.08)";
        let borderCol = "rgba(42, 183, 169, 0.52)";
        let midCol = "rgba(42, 183, 169, 0.30)";

        if (isFib) {
          fillCol = "rgba(217, 164, 65, 0.10)";
          borderCol = "rgba(217, 164, 65, 0.65)";
          midCol = "rgba(217, 164, 65, 0.32)";
        } else if (isBull) {
          fillCol = "rgba(46, 204, 143, 0.11)";
          borderCol = "rgba(46, 204, 143, 0.68)";
          midCol = "rgba(46, 204, 143, 0.35)";
        } else if (isBear) {
          fillCol = "rgba(229, 83, 83, 0.11)";
          borderCol = "rgba(229, 83, 83, 0.68)";
          midCol = "rgba(229, 83, 83, 0.35)";
        }

        ctx.fillStyle = fillCol;
        ctx.fillRect(b.x1, b.rectTop, b.rectW, b.rectH);

        ctx.strokeStyle = borderCol;
        ctx.lineWidth = Math.max(1, Math.round(1 * vRatio));
        ctx.setLineDash(isFib ? [3 * hRatio, 3 * hRatio] : []);
        ctx.strokeRect(b.x1 + 0.5, b.rectTop + 0.5, Math.max(1, b.rectW - 1), Math.max(1, b.rectH - 1));

        // Subtle proximal ray extending to right edge for visible origin POIs
        if (!isAsian && !b.isRightBand && b.x2 < width - 6 * hRatio) {
          const proxY = isBull ? b.rectTop + 0.5 : b.rectTop + b.rectH - 0.5;
          ctx.save();
          ctx.strokeStyle = midCol;
          ctx.lineWidth = Math.max(1, Math.round(1 * vRatio));
          ctx.setLineDash([4 * hRatio, 4 * hRatio]);
          ctx.beginPath();
          ctx.moveTo(b.x2, proxY);
          ctx.lineTo(width, proxY);
          ctx.stroke();
          ctx.restore();
        }

        // Asian Range dashed extensions
        if (isAsian && b.x1 + b.rectW < width - 4 * hRatio) {
          ctx.save();
          ctx.strokeStyle = "rgba(42, 183, 169, 0.36)";
          ctx.lineWidth = Math.max(1, Math.round(1 * vRatio));
          ctx.setLineDash([4 * hRatio, 4 * hRatio]);
          ctx.beginPath();
          ctx.moveTo(b.x1 + b.rectW, b.rectTop + 0.5);
          ctx.lineTo(width, b.rectTop + 0.5);
          ctx.moveTo(b.x1 + b.rectW, b.rectTop + b.rectH - 0.5);
          ctx.lineTo(width, b.rectTop + b.rectH - 0.5);
          ctx.stroke();
          ctx.restore();
        }

        // 50% midline
        if (vis.midlines && b.rectH >= 14 * vRatio) {
          const yMid = Math.round(b.rectTop + b.rectH / 2) + 0.5;
          ctx.save();
          ctx.strokeStyle = midCol;
          ctx.lineWidth = Math.max(1, Math.round(1 * vRatio));
          ctx.setLineDash([3 * hRatio, 3 * hRatio]);
          ctx.beginPath();
          ctx.moveTo(b.x1, yMid);
          ctx.lineTo(b.x1 + b.rectW, yMid);
          ctx.stroke();
          ctx.restore();
        }
      }

      // 2. Annotations (Structure Break lines)
      for (const a of annotations) {
        if (a.kind !== "line") continue;
        const y = toY(a.price);
        const xStart = toX(a.startTime);
        const xEnd = toX(a.endTime);
        if (y === null || xStart === null || xEnd === null) continue;
        ctx.save();
        ctx.strokeStyle = a.color || "#2ecc8f";
        ctx.lineWidth = Math.max(1.5, Math.round(1.5 * vRatio));
        ctx.setLineDash(a.dashed ? [4 * hRatio, 3 * hRatio] : []);
        ctx.beginPath();
        ctx.moveTo(Math.min(xStart, xEnd), y + 0.5);
        ctx.lineTo(Math.max(xStart, xEnd), y + 0.5);
        ctx.stroke();
        ctx.restore();
      }

      // 3. Trade Entry & Exit Visualizations (OPEN + CLOSED trades)
      if (vis.trades) {
        for (const t of trades) {
          if (!t.entry) continue;
          const yEntry = toY(t.entry);
          const ySl = t.sl ? toY(t.sl) : null;
          const yTp1 = t.tp1 ? toY(t.tp1) : null;
          const yTp2 = t.tp2 ? toY(t.tp2) : null;
          if (yEntry === null) continue;

          if (t.status === "OPEN") {
            let xStart = t.entryTime ? toX(t.entryTime) : Math.round(width * 0.65);
            if (xStart === null) xStart = Math.round(width * 0.65);
            const boxW = Math.max(16 * hRatio, width - xStart);

            if (yTp2 !== null) {
              ctx.fillStyle = "rgba(46, 204, 143, 0.08)";
              ctx.fillRect(xStart, Math.min(yEntry, yTp2), boxW, Math.max(2 * vRatio, Math.abs(yTp2 - yEntry)));
            }
            if (yTp1 !== null) {
              ctx.fillStyle = "rgba(46, 204, 143, 0.14)";
              ctx.fillRect(xStart, Math.min(yEntry, yTp1), boxW, Math.max(2 * vRatio, Math.abs(yTp1 - yEntry)));
            }
            if (ySl !== null) {
              ctx.fillStyle = "rgba(229, 83, 83, 0.14)";
              ctx.fillRect(xStart, Math.min(yEntry, ySl), boxW, Math.max(2 * vRatio, Math.abs(ySl - yEntry)));
            }

            ctx.strokeStyle = "#eef2f6";
            ctx.lineWidth = Math.max(1.5, Math.round(1.5 * vRatio));
            ctx.setLineDash([]);
            ctx.beginPath();
            ctx.moveTo(xStart, yEntry + 0.5);
            ctx.lineTo(width, yEntry + 0.5);
            ctx.stroke();
          } else {
            // Closed trade: draw entry -> exit connector if coordinates are on chart, or subtle reference lines
            const xIn = toX(t.entryTime || t.time);
            const xOut = t.exitTime ? toX(t.exitTime) : null;
            const yExit = t.exitPrice ? toY(t.exitPrice) : null;
            const win = (t.pnl || 0) >= 0;
            const legCol = win ? "rgba(46, 204, 143, 0.78)" : "rgba(229, 83, 83, 0.78)";

            if (xIn !== null && xOut !== null && yExit !== null) {
              ctx.save();
              ctx.strokeStyle = legCol;
              ctx.lineWidth = Math.max(2, Math.round(2 * vRatio));
              ctx.setLineDash([5 * hRatio, 3 * hRatio]);
              ctx.beginPath();
              ctx.moveTo(xIn, yEntry);
              ctx.lineTo(xOut, yExit);
              ctx.stroke();
              ctx.restore();
            } else {
              // Short left/right dashed ray for entry & exit price when bar is off-screen
              ctx.save();
              ctx.strokeStyle = "rgba(238, 242, 246, 0.25)";
              ctx.lineWidth = Math.max(1, Math.round(1 * vRatio));
              ctx.setLineDash([3 * hRatio, 4 * hRatio]);
              ctx.beginPath();
              ctx.moveTo(Math.round(width * 0.65), yEntry + 0.5);
              ctx.lineTo(width, yEntry + 0.5);
              if (yExit !== null) {
                ctx.strokeStyle = win ? "rgba(46, 204, 143, 0.35)" : "rgba(229, 83, 83, 0.35)";
                ctx.moveTo(Math.round(width * 0.65), yExit + 0.5);
                ctx.lineTo(width, yExit + 0.5);
              }
              ctx.stroke();
              ctx.restore();
            }
          }
        }
      }

      ctx.restore();
    });
  }
}

class ZoneTopRenderer {
  constructor(source) {
    this._source = source;
  }

  draw(target) {
    target.useBitmapCoordinateSpace((scope) => {
      if (!this._source._chart || !this._source._series) return;
      const { ctx, hRatio, vRatio, width, toX, toY, drawTag } = createOverlayHelpers(this._source, scope);
      const vis = this._source._visibility;
      const zones = this._source._zones || [];
      const trades = this._source._trades || [];
      const digits = this._source._digits || 5;
      const occupied = [];

      ctx.save();

      // 1. Clean Non-Overlapping Zone Labels
      for (const z of zones) {
        const isAsian = z.type === "ASIAN_RANGE";
        const isFib = z.type === "FIB_OTE";
        const isBull = !isAsian && !isFib && z.direction >= 0;
        const isBear = !isAsian && !isFib && z.direction < 0;

        if (isAsian && !vis.asian) continue;
        if (isBull && !vis.bullPoi) continue;
        if (isBear && !vis.bearPoi) continue;

        const b = computeZoneBounds(z, width, hRatio, vRatio, toX, toY);
        if (!b) continue;

        let borderCol = "rgba(42, 183, 169, 0.68)";
        let tagText = "#45cbbd";
        if (isFib) {
          borderCol = "rgba(217, 164, 65, 0.72)";
          tagText = "#d9a441";
        } else if (isBull) {
          borderCol = "rgba(46, 204, 143, 0.78)";
          tagText = "#2ecc8f";
        } else if (isBear) {
          borderCol = "rgba(229, 83, 83, 0.78)";
          tagText = "#e55353";
        }

        let kindTag = z.poiKind || "POI";
        if (z.timeframe) kindTag = `${z.timeframe} ${kindTag}`;

        const labelText = z.label
          ? z.label
          : (isAsian
              ? `Asian ${z.bottom.toFixed(digits)}-${z.top.toFixed(digits)}`
              : `${kindTag} ${z.bottom.toFixed(digits)}-${z.top.toFixed(digits)}`);

        let labelX = b.isRightBand ? b.x2 - Math.round(4 * hRatio) : b.x1;
        let alignRight = b.isRightBand;
        let labelY = isAsian
          ? b.rectTop + Math.round(4 * vRatio)
          : (isBull ? b.rectTop + b.rectH + Math.round(4 * vRatio) : b.rectTop - Math.round(21 * vRatio));

        drawTag(labelText, labelX, labelY, "rgba(11, 15, 20, 0.94)", tagText, alignRight, borderCol, occupied);
      }

      // 2. Trade Entry & Exit Nodes and Price Pills
      if (vis.trades) {
        for (const t of trades) {
          if (!t.entry) continue;
          const yEntry = toY(t.entry);
          const ySl = t.sl ? toY(t.sl) : null;
          const yTp1 = t.tp1 ? toY(t.tp1) : null;
          const yTp2 = t.tp2 ? toY(t.tp2) : null;
          if (yEntry === null) continue;

          if (t.status === "OPEN") {
            const xIn = toX(t.entryTime || t.time);
            if (xIn !== null) {
              ctx.fillStyle = "#2ab7a9";
              ctx.beginPath();
              ctx.arc(xIn, yEntry, Math.max(4, Math.round(4 * hRatio)), 0, Math.PI * 2);
              ctx.fill();
              ctx.strokeStyle = "#eef2f6";
              ctx.lineWidth = Math.max(1.5, Math.round(1.5 * vRatio));
              ctx.stroke();
            }
            const xRight = width - Math.round(6 * hRatio);
            if (yTp2 !== null) {
              drawTag(`TP2 ${t.tp2.toFixed(digits)}`, xRight, yTp2 - Math.round(18 * vRatio), "rgba(11, 15, 20, 0.95)", "#2ecc8f", true, "rgba(46, 204, 143, 0.6)", occupied);
            }
            if (yTp1 !== null) {
              drawTag(`TP1 ${t.tp1.toFixed(digits)}`, xRight, yTp1 - Math.round(9 * vRatio), "rgba(11, 15, 20, 0.95)", "#2ecc8f", true, "rgba(46, 204, 143, 0.7)", occupied);
            }
            if (ySl !== null) {
              drawTag(`SL ${t.sl.toFixed(digits)}`, xRight, ySl + Math.round(4 * vRatio), "rgba(11, 15, 20, 0.95)", "#e55353", true, "rgba(229, 83, 83, 0.7)", occupied);
            }
            drawTag(`${t.direction} IN ${t.entry.toFixed(digits)}`, xRight, yEntry - Math.round(9 * vRatio), "rgba(11, 15, 20, 0.96)", "#eef2f6", true, "#2ab7a9", occupied);
          } else {
            const xIn = toX(t.entryTime || t.time);
            const xOut = t.exitTime ? toX(t.exitTime) : null;
            const yExit = t.exitPrice ? toY(t.exitPrice) : null;
            const win = (t.pnl || 0) >= 0;
            const exCol = win ? "#2ecc8f" : "#e55353";
            const pnlStr = `${win ? "+" : ""}$${(t.pnl || 0).toFixed(2)}`;
            const targetLbl = t.targetStatus || "Closed";

            if (xIn !== null) {
              ctx.fillStyle = "#2ab7a9";
              ctx.beginPath();
              ctx.arc(xIn, yEntry, Math.max(4, Math.round(4 * hRatio)), 0, Math.PI * 2);
              ctx.fill();
              ctx.strokeStyle = "#eef2f6";
              ctx.lineWidth = Math.max(1.5, Math.round(1.5 * vRatio));
              ctx.stroke();
              drawTag(`IN ${t.entry.toFixed(digits)}`, xIn, yEntry - Math.round(22 * vRatio), "rgba(11, 15, 20, 0.95)", "#eef2f6", false, "#2ab7a9", occupied);
            } else {
              drawTag(`#${t.ticket} IN ${t.entry.toFixed(digits)}`, width - Math.round(6 * hRatio), yEntry - Math.round(9 * vRatio), "rgba(11, 15, 20, 0.92)", "#b7c2d0", true, "#2ab7a9", occupied);
            }

            if (yExit !== null) {
              if (xOut !== null) {
                ctx.fillStyle = exCol;
                ctx.beginPath();
                ctx.arc(xOut, yExit, Math.max(4.5, Math.round(4.5 * hRatio)), 0, Math.PI * 2);
                ctx.fill();
                ctx.strokeStyle = "#eef2f6";
                ctx.lineWidth = Math.max(1.5, Math.round(1.5 * vRatio));
                ctx.stroke();
                drawTag(`${targetLbl} ${t.exitPrice.toFixed(digits)} (${pnlStr})`, xOut, yExit + Math.round(8 * vRatio), "rgba(11, 15, 20, 0.96)", exCol, false, exCol, occupied);
              } else {
                drawTag(`${targetLbl} ${t.exitPrice.toFixed(digits)} (${pnlStr})`, width - Math.round(6 * hRatio), yExit + Math.round(6 * vRatio), "rgba(11, 15, 20, 0.95)", exCol, true, exCol, occupied);
              }
            }
          }
        }
      }

      ctx.restore();
    });
  }
}

class ZoneBottomPaneView {
  constructor(source) { this._renderer = new ZoneBottomRenderer(source); }
  zOrder() { return "bottom"; }
  renderer() { return this._renderer; }
}

class ZoneTopPaneView {
  constructor(source) { this._renderer = new ZoneTopRenderer(source); }
  zOrder() { return "top"; }
  renderer() { return this._renderer; }
}

class ZoneOverlayPrimitive {
  constructor() {
    this._chart = null;
    this._series = null;
    this._requestUpdate = null;
    this._zones = [];
    this._trades = [];
    this._annotations = [];
    this._digits = 5;
    this._visibility = {
      asian: true,
      bullPoi: true,
      bearPoi: true,
      trades: true,
      midlines: true,
    };
    this._paneViews = [new ZoneBottomPaneView(this), new ZoneTopPaneView(this)];
  }

  attached({ chart, series, requestUpdate }) {
    this._chart = chart;
    this._series = series;
    this._requestUpdate = requestUpdate;
  }

  detached() {
    this._chart = null;
    this._series = null;
    this._requestUpdate = null;
  }

  paneViews() { return this._paneViews; }

  setZones(zones, digits) {
    this._zones = Array.isArray(zones) ? zones : [];
    if (digits) this._digits = digits;
    if (this._requestUpdate) this._requestUpdate();
  }

  setTrades(trades) {
    this._trades = Array.isArray(trades) ? trades : [];
    if (this._requestUpdate) this._requestUpdate();
  }

  setAnnotations(annotations) {
    this._annotations = Array.isArray(annotations) ? annotations : [];
    if (this._requestUpdate) this._requestUpdate();
  }

  setVisibility(partial) {
    this._visibility = Object.assign({}, this._visibility, partial);
    if (this._requestUpdate) this._requestUpdate();
  }
}

window.ZoneOverlayPrimitive = ZoneOverlayPrimitive;
