// ==========================================================================
// TradingView-Style Shaded Zone & Structure Overlay (Lightweight Charts v4.1)
// Two-pass PaneViews:
//   - "bottom": shaded boxes, borders, midlines, R:R shading behind candles
//   - "top":    crisp structure break markers & non-overlapping tags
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

  const drawTag = (text, x, y, bgColor, textColor, alignRight = false, borderColor = null) => {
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
    const ry = Math.max(3 * vRatio, Math.min(height - boxH - 3 * vRatio, y));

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
    return { rx, ry, boxW, boxH };
  };

  return { ctx, hRatio, vRatio, width, height, toX, toY, drawTag };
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

      // 1. Zones (Asian Range + Compact POI Origin Boxes)
      for (const z of zones) {
        const isAsian = z.type === "ASIAN_RANGE";
        const isFib = z.type === "FIB_OTE";
        const isBull = !isAsian && !isFib && z.direction >= 0;
        const isBear = !isAsian && !isFib && z.direction < 0;

        if (isAsian && !vis.asian) continue;
        if (isBull && !vis.bullPoi) continue;
        if (isBear && !vis.bearPoi) continue;

        const yTop = toY(z.top);
        const yBot = toY(z.bottom);
        if (yTop === null || yBot === null) continue;

        const rectTop = Math.min(yTop, yBot);
        const rectH = Math.max(2 * vRatio, Math.abs(yBot - yTop));

        let x1 = toX(z.startTime);
        if (x1 === null) x1 = 0;
        x1 = Math.max(0, Math.min(width - 14 * hRatio, x1));

        const maxCompactPoiW = Math.round(105 * hRatio);
        let x2 = isAsian ? width : Math.min(width, x1 + maxCompactPoiW);
        if (z.endTime && z.endTime > 0) {
          const endCoord = toX(z.endTime);
          if (endCoord !== null && endCoord > x1 + 6 * hRatio) {
            x2 = isAsian ? Math.min(width, endCoord) : Math.min(width, endCoord, x1 + maxCompactPoiW);
          }
        }
        const rectW = Math.max(16 * hRatio, x2 - x1);

        let fillCol = "rgba(42, 183, 169, 0.09)";
        let borderCol = "rgba(42, 183, 169, 0.60)";
        let midCol = "rgba(42, 183, 169, 0.35)";

        if (isFib) {
          fillCol = "rgba(217, 164, 65, 0.12)";
          borderCol = "rgba(217, 164, 65, 0.72)";
          midCol = "rgba(217, 164, 65, 0.35)";
        } else if (isBull) {
          fillCol = "rgba(46, 204, 143, 0.14)";
          borderCol = "rgba(46, 204, 143, 0.78)";
          midCol = "rgba(46, 204, 143, 0.42)";
        } else if (isBear) {
          fillCol = "rgba(229, 83, 83, 0.14)";
          borderCol = "rgba(229, 83, 83, 0.78)";
          midCol = "rgba(229, 83, 83, 0.42)";
        }

        ctx.fillStyle = fillCol;
        ctx.fillRect(x1, rectTop, rectW, rectH);

        ctx.strokeStyle = borderCol;
        ctx.lineWidth = Math.max(1, Math.round(1 * vRatio));
        ctx.setLineDash(isFib ? [3 * hRatio, 3 * hRatio] : []);
        ctx.strokeRect(x1 + 0.5, rectTop + 0.5, Math.max(1, rectW - 1), Math.max(1, rectH - 1));

        // Asian Range dashed sweep lines extending right
        if (isAsian && x1 + rectW < width - 4 * hRatio) {
          ctx.save();
          ctx.strokeStyle = "rgba(42, 183, 169, 0.38)";
          ctx.lineWidth = Math.max(1, Math.round(1 * vRatio));
          ctx.setLineDash([4 * hRatio, 4 * hRatio]);
          ctx.beginPath();
          ctx.moveTo(x1 + rectW, rectTop + 0.5);
          ctx.lineTo(width, rectTop + 0.5);
          ctx.moveTo(x1 + rectW, rectTop + rectH - 0.5);
          ctx.lineTo(width, rectTop + rectH - 0.5);
          ctx.stroke();
          ctx.restore();
        }

        // 50% midline inside box
        if (vis.midlines && rectH >= 14 * vRatio) {
          const yMid = Math.round(rectTop + rectH / 2) + 0.5;
          ctx.save();
          ctx.strokeStyle = midCol;
          ctx.lineWidth = Math.max(1, Math.round(1 * vRatio));
          ctx.setLineDash([3 * hRatio, 3 * hRatio]);
          ctx.beginPath();
          ctx.moveTo(x1, yMid);
          ctx.lineTo(x1 + rectW, yMid);
          ctx.stroke();
          ctx.restore();
        }
      }

      // 2. Structure Break Lines (behind candles, crisp endpoints)
      for (const a of annotations) {
        if (a.kind !== "line") continue;
        const y = toY(a.price);
        const xStart = toX(a.startTime);
        const xEnd = toX(a.endTime);
        if (y === null || xStart === null || xEnd === null) continue;

        const x1 = Math.min(xStart, xEnd);
        const x2 = Math.max(xStart, xEnd);
        const col = a.color || "#2ecc8f";

        ctx.save();
        ctx.strokeStyle = col;
        ctx.lineWidth = Math.max(1.5, Math.round(1.5 * vRatio));
        ctx.setLineDash(a.dashed ? [4 * hRatio, 3 * hRatio] : []);
        ctx.beginPath();
        ctx.moveTo(x1, y + 0.5);
        ctx.lineTo(x2, y + 0.5);
        ctx.stroke();
        ctx.restore();
      }

      // 3. Trade Risk/Reward Shaded Regions
      for (const t of trades) {
        if (t.status !== "OPEN" || !t.entry) continue;
        const yEntry = toY(t.entry);
        const ySl = t.sl ? toY(t.sl) : null;
        const yTp1 = t.tp1 ? toY(t.tp1) : null;
        const yTp2 = t.tp2 ? toY(t.tp2) : null;
        if (yEntry === null) continue;

        let xStart = t.startTime ? toX(t.startTime) : Math.round(width * 0.68);
        if (xStart === null) xStart = Math.round(width * 0.68);
        let xEnd = t.endTime ? toX(t.endTime) : width;
        if (xEnd === null || xEnd <= xStart + 10 * hRatio) xEnd = width;
        const boxW = Math.max(12 * hRatio, xEnd - xStart);

        if (yTp2 !== null) {
          const top = Math.min(yEntry, yTp2);
          ctx.fillStyle = "rgba(46, 204, 143, 0.09)";
          ctx.fillRect(xStart, top, boxW, Math.max(2 * vRatio, Math.abs(yTp2 - yEntry)));
        }
        if (yTp1 !== null) {
          const top = Math.min(yEntry, yTp1);
          ctx.fillStyle = "rgba(46, 204, 143, 0.14)";
          ctx.fillRect(xStart, top, boxW, Math.max(2 * vRatio, Math.abs(yTp1 - yEntry)));
        }
        if (ySl !== null) {
          const top = Math.min(yEntry, ySl);
          ctx.fillStyle = "rgba(229, 83, 83, 0.15)";
          ctx.fillRect(xStart, top, boxW, Math.max(2 * vRatio, Math.abs(ySl - yEntry)));
        }

        ctx.strokeStyle = "#eef2f6";
        ctx.lineWidth = Math.max(1, Math.round(1.5 * vRatio));
        ctx.setLineDash([]);
        ctx.beginPath();
        ctx.moveTo(xStart, yEntry + 0.5);
        ctx.lineTo(xEnd, yEntry + 0.5);
        ctx.stroke();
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
      const annotations = this._source._annotations || [];
      const digits = this._source._digits || 5;

      ctx.save();

      // 1. Zone Labels (Top layer, crisp & legible)
      for (const z of zones) {
        const isAsian = z.type === "ASIAN_RANGE";
        const isFib = z.type === "FIB_OTE";
        const isBull = !isAsian && !isFib && z.direction >= 0;
        const isBear = !isAsian && !isFib && z.direction < 0;

        if (isAsian && !vis.asian) continue;
        if (isBull && !vis.bullPoi) continue;
        if (isBear && !vis.bearPoi) continue;

        const yTop = toY(z.top);
        const yBot = toY(z.bottom);
        if (yTop === null || yBot === null) continue;

        const rectTop = Math.min(yTop, yBot);
        const rectH = Math.max(2 * vRatio, Math.abs(yBot - yTop));

        let x1 = toX(z.startTime);
        if (x1 === null) x1 = 0;
        x1 = Math.max(0, Math.min(width - 14 * hRatio, x1));

        const maxCompactPoiW = Math.round(105 * hRatio);
        let x2 = isAsian ? width : Math.min(width, x1 + maxCompactPoiW);
        if (z.endTime && z.endTime > 0) {
          const endCoord = toX(z.endTime);
          if (endCoord !== null && endCoord > x1 + 6 * hRatio) {
            x2 = isAsian ? Math.min(width, endCoord) : Math.min(width, endCoord, x1 + maxCompactPoiW);
          }
        }
        const rectW = Math.max(16 * hRatio, x2 - x1);

        let borderCol = "rgba(42, 183, 169, 0.72)";
        let tagText = "#45cbbd";
        if (isFib) {
          borderCol = "rgba(217, 164, 65, 0.78)";
          tagText = "#d9a441";
        } else if (isBull) {
          borderCol = "rgba(46, 204, 143, 0.80)";
          tagText = "#2ecc8f";
        } else if (isBear) {
          borderCol = "rgba(229, 83, 83, 0.80)";
          tagText = "#e55353";
        }

        let kindTag = z.poiKind || "POI";
        if (z.timeframe) kindTag = `${kindTag} ${z.timeframe}`;

        const labelText = z.label
          ? z.label
          : (isAsian
              ? `Asian ${z.bottom.toFixed(digits)}-${z.top.toFixed(digits)}`
              : `${kindTag} ${isBull ? "Bull" : "Bear"} ${z.bottom.toFixed(digits)}-${z.top.toFixed(digits)}`);

        let labelX = x1;
        let labelY = rectTop + Math.round(5 * vRatio);
        let alignRight = false;

        if (z.labelSide === "left") {
          labelX = x1 - Math.round(6 * hRatio);
          labelY = rectTop + Math.round(rectH / 2) - Math.round(9 * vRatio);
          alignRight = true;
        } else if (z.labelSide === "bottom") {
          labelY = rectTop + rectH + Math.round(5 * vRatio);
        } else if (z.labelSide === "top") {
          labelY = rectTop - Math.round(22 * vRatio);
        } else if (!isAsian && !isFib) {
          labelY = isBull ? rectTop + rectH + Math.round(5 * vRatio) : rectTop - Math.round(22 * vRatio);
        }

        drawTag(labelText, labelX, labelY, "rgba(11, 15, 20, 0.94)", tagText, alignRight, borderCol);
      }

      // 2. Structure Break Nodes & Labels
      for (const a of annotations) {
        if (a.kind === "line") {
          const y = toY(a.price);
          const xStart = toX(a.startTime);
          const xEnd = toX(a.endTime);
          if (y === null || xStart === null || xEnd === null) continue;

          const x1 = Math.min(xStart, xEnd);
          const x2 = Math.max(xStart, xEnd);
          const col = a.color || "#2ecc8f";

          ctx.fillStyle = col;
          ctx.beginPath();
          ctx.arc(x1, y, Math.max(2.5, Math.round(2.5 * hRatio)), 0, Math.PI * 2);
          ctx.fill();

          if (a.markBreak) {
            ctx.beginPath();
            ctx.arc(x2, y, Math.max(4.5, Math.round(4.5 * hRatio)), 0, Math.PI * 2);
            ctx.fillStyle = "rgba(11, 15, 20, 0.96)";
            ctx.fill();
            ctx.strokeStyle = col;
            ctx.lineWidth = Math.max(1.5, Math.round(1.5 * vRatio));
            ctx.stroke();
          }

          if (a.label) {
            const labelY = a.above ? y - Math.round(22 * vRatio) : y + Math.round(6 * vRatio);
            const anchorX = a.align === "left" ? x1 : (a.align === "mid" ? Math.round((x1 + x2) / 2) : x2);
            drawTag(a.label, anchorX, labelY, "rgba(11, 15, 20, 0.95)", col, a.align === "left", col);
          }
        } else if (a.kind === "point") {
          const x = toX(a.time);
          const y = toY(a.price);
          if (x === null || y === null) continue;
          const col = a.color || "#eef2f6";

          ctx.fillStyle = col;
          ctx.beginPath();
          ctx.arc(x, y, Math.max(3, Math.round(3.5 * hRatio)), 0, Math.PI * 2);
          ctx.fill();

          if (a.label) {
            const labelY = a.above ? y - Math.round(22 * vRatio) : y + Math.round(7 * vRatio);
            drawTag(a.label, x - Math.round(14 * hRatio), labelY, "rgba(11, 15, 20, 0.94)", col, false, a.outline ? col : null);
          }
        }
      }

      // 3. Trade Price Tags (Aligned cleanly to right edge)
      for (const t of trades) {
        if (t.status !== "OPEN" || !t.entry) continue;
        const yEntry = toY(t.entry);
        const ySl = t.sl ? toY(t.sl) : null;
        const yTp1 = t.tp1 ? toY(t.tp1) : null;
        const yTp2 = t.tp2 ? toY(t.tp2) : null;
        if (yEntry === null) continue;

        let xEnd = t.endTime ? toX(t.endTime) : width;
        if (xEnd === null) xEnd = width;

        if (yTp2 !== null) {
          drawTag(`TP2 ${t.tp2.toFixed(digits)} (25%)`, xEnd - Math.round(6 * hRatio), yTp2 - Math.round(20 * vRatio), "rgba(11, 15, 20, 0.95)", "#2ecc8f", true, "rgba(46, 204, 143, 0.6)");
        }
        if (yTp1 !== null) {
          drawTag(`TP1 ${t.tp1.toFixed(digits)} (75% + BE)`, xEnd - Math.round(6 * hRatio), yTp1 - Math.round(10 * vRatio), "rgba(11, 15, 20, 0.95)", "#2ecc8f", true, "rgba(46, 204, 143, 0.7)");
        }
        if (ySl !== null) {
          drawTag(`SL ${t.sl.toFixed(digits)}`, xEnd - Math.round(6 * hRatio), ySl + Math.round(4 * vRatio), "rgba(11, 15, 20, 0.95)", "#e55353", true, "rgba(229, 83, 83, 0.7)");
        }
        drawTag(`Entry ${t.entry.toFixed(digits)}`, xEnd - Math.round(6 * hRatio), yEntry - Math.round(9 * vRatio), "rgba(11, 15, 20, 0.96)", "#eef2f6", true, "#8794a6");
      }

      ctx.restore();
    });
  }
}

class ZoneBottomPaneView {
  constructor(source) {
    this._renderer = new ZoneBottomRenderer(source);
  }
  zOrder() { return "bottom"; }
  renderer() { return this._renderer; }
}

class ZoneTopPaneView {
  constructor(source) {
    this._renderer = new ZoneTopRenderer(source);
  }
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
      midlines: true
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

  paneViews() {
    return this._paneViews;
  }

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
