"""
Trade Screenshot & Confluence Report Engine for LiquiditySweep Dashboard.
Generates dark-slate PNG chart + confluence breakdown cards using Pillow,
and dispatches photo reports via Telegram Bot API or Discord Webhooks.
"""

import json
import mimetypes
import os
import re
import sqlite3
import time
import urllib.error
import urllib.request
import uuid
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional, Tuple

from PIL import Image, ImageDraw, ImageFont


# ---------------------------------------------------------------------------
# Color Palette (aligned with tokens.css)
# ---------------------------------------------------------------------------
C_BG = (11, 15, 20)
C_PANEL = (17, 22, 30)
C_ELEVATED = (22, 28, 38)
C_BORDER = (36, 46, 61)
C_TEXT = (238, 242, 246)
C_SEC = (183, 194, 208)
C_MUTED = (135, 148, 166)
C_ACCENT = (42, 183, 169)
C_BULL = (46, 204, 143)
C_BEAR = (229, 83, 83)
C_AMBER = (217, 164, 65)


def _load_font(size: int, mono: bool = False) -> ImageFont.ImageFont:
    candidates = []
    if mono:
        candidates = [
            "C:/Windows/Fonts/consolab.ttf",
            "C:/Windows/Fonts/consola.ttf",
            "/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf",
            "/usr/share/fonts/truetype/liberation/LiberationMono-Regular.ttf",
        ]
    else:
        candidates = [
            "C:/Windows/Fonts/segoeui.ttf",
            "C:/Windows/Fonts/arial.ttf",
            "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
            "/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf",
        ]
    for path in candidates:
        if os.path.exists(path):
            try:
                return ImageFont.truetype(path, size)
            except Exception:
                continue
    return ImageFont.load_default()


def _digits_for_symbol(symbol: str) -> int:
    s = (symbol or "").upper()
    if "XAU" in s or "GOLD" in s:
        return 2
    if "JPY" in s:
        return 3
    return 5


def _fmt_price(price: Optional[float], digits: int) -> str:
    if not price or price <= 0:
        return "-"
    return f"{price:.{digits}f}"


def _fmt_ts(ts: Optional[int]) -> str:
    if not ts or ts <= 0:
        return "-"
    try:
        return datetime.fromtimestamp(int(ts), tz=timezone.utc).strftime("%Y-%m-%d %H:%M UTC")
    except Exception:
        return "-"


def parse_execution_log(log_path: str) -> Dict[int, Dict[str, Any]]:
    """
    Parse MQL5 execution_log.csv to reconstruct full setup confluences,
    entry/exit timestamps, target hits, and close prices per ticket.
    """
    by_ticket: Dict[int, Dict[str, Any]] = {}
    if not log_path or not os.path.exists(log_path):
        return by_ticket

    last_tap_by_sym_date: Dict[Tuple[str, str], Dict[str, Any]] = {}
    last_pattern_by_sym_date: Dict[Tuple[str, str], Dict[str, Any]] = {}

    try:
        with open(log_path, "r", encoding="utf-8", errors="ignore") as f:
            header_line = f.readline()
            if not header_line:
                return by_ticket
            headers = [h.strip() for h in header_line.strip().split(",")]
            col_idx = {name: i for i, name in enumerate(headers)}

            def col(parts: List[str], name: str, default: str = "") -> str:
                idx = col_idx.get(name, -1)
                if idx < 0 or idx >= len(parts):
                    return default
                val = parts[idx].strip()
                return "" if val in ("(null)", "NONE", "NULL") else val

            def col_f(parts: List[str], name: str) -> float:
                v = col(parts, name)
                try:
                    return float(v) if v else 0.0
                except ValueError:
                    return 0.0

            def col_ts(parts: List[str], name: str) -> int:
                v = col(parts, name)
                if not v:
                    return 0
                for fmt in ("%Y.%m.%d %H:%M:%S", "%Y.%m.%d %H:%M"):
                    try:
                        return int(datetime.strptime(v, fmt).replace(tzinfo=timezone.utc).timestamp())
                    except ValueError:
                        continue
                return 0

            for raw in f:
                raw = raw.strip()
                if not raw:
                    continue
                parts = raw.split(",")
                stage = col(parts, "Stage")
                symbol = col(parts, "Symbol")
                date_str = col(parts, "Date")
                note = col(parts, "Note")

                if stage == "ZONE_TAP" and symbol:
                    m_poi = re.search(r"Tapped\s+([A-Z0-9_]+)\s*\(([^)]+)\)", note)
                    last_tap_by_sym_date[(symbol, date_str)] = {
                        "poiType": m_poi.group(1) if m_poi else "",
                        "poiTf": m_poi.group(2) if m_poi else "",
                        "tapTime": col_ts(parts, "TapTime") or col_ts(parts, "Timestamp"),
                        "tapPrice": col_f(parts, "TapPrice"),
                    }
                    continue

                if stage == "PATTERN_SELECTED" and symbol:
                    last_pattern_by_sym_date[(symbol, date_str)] = {
                        "patternType": col(parts, "PatternType"),
                        "patternTf": col(parts, "PatternTF"),
                        "fib618": col_f(parts, "Fib618"),
                        "fib786": col_f(parts, "Fib786"),
                        "fib700": col_f(parts, "Fib700"),
                    }
                    continue

                ord_t = int(col_f(parts, "OrderTicket"))
                pos_t = int(col_f(parts, "PosTicket"))
                ticket = pos_t or ord_t
                if ticket <= 0:
                    continue

                rec = by_ticket.setdefault(ticket, {
                    "ticket": ticket,
                    "symbol": symbol,
                    "asianHigh": 0.0,
                    "asianLow": 0.0,
                    "bias": "",
                    "poiType": "",
                    "poiTf": "",
                    "tapTime": 0,
                    "tapPrice": 0.0,
                    "sweepExtreme": 0.0,
                    "mssTime": 0,
                    "mssTf": "",
                    "dispBody": 0.0,
                    "fib618": 0.0,
                    "fib786": 0.0,
                    "fib700": 0.0,
                    "patternType": "",
                    "patternTf": "",
                    "entryPrice": 0.0,
                    "stopLoss": 0.0,
                    "lotSize": 0.0,
                    "intendedRisk": 0.0,
                    "actualRisk": 0.0,
                    "entryTime": 0,
                    "exitTime": 0,
                    "exitPrice": 0.0,
                    "tp1Hit": False,
                    "tp2Hit": False,
                    "slHit": False,
                    "closeReason": "",
                    "notes": [],
                })

                if note:
                    rec["notes"].append(f"[{stage}] {note}")

                if stage == "ORDER_PLACED":
                    tap_ctx = last_tap_by_sym_date.get((symbol, date_str), {})
                    pat_ctx = last_pattern_by_sym_date.get((symbol, date_str), {})
                    rec.update({
                        "asianHigh": col_f(parts, "AsianHigh") or rec["asianHigh"],
                        "asianLow": col_f(parts, "AsianLow") or rec["asianLow"],
                        "bias": col(parts, "Bias") or rec["bias"],
                        "poiType": tap_ctx.get("poiType", rec["poiType"]),
                        "poiTf": tap_ctx.get("poiTf", rec["poiTf"]),
                        "tapTime": col_ts(parts, "TapTime") or tap_ctx.get("tapTime", 0),
                        "tapPrice": col_f(parts, "TapPrice") or tap_ctx.get("tapPrice", 0.0),
                        "sweepExtreme": col_f(parts, "SweepExtreme") or rec["sweepExtreme"],
                        "mssTime": col_ts(parts, "MSSTime") or rec["mssTime"],
                        "mssTf": col(parts, "MSSTF") or rec["mssTf"],
                        "dispBody": col_f(parts, "DispBody") or rec["dispBody"],
                        "fib618": col_f(parts, "Fib618") or pat_ctx.get("fib618", 0.0),
                        "fib786": col_f(parts, "Fib786") or pat_ctx.get("fib786", 0.0),
                        "fib700": col_f(parts, "Fib700") or pat_ctx.get("fib700", 0.0),
                        "patternType": col(parts, "PatternType") or pat_ctx.get("patternType", ""),
                        "patternTf": col(parts, "PatternTF") or pat_ctx.get("patternTf", ""),
                        "entryPrice": col_f(parts, "EntryPrice") or rec["entryPrice"],
                        "stopLoss": col_f(parts, "StopLoss") or rec["stopLoss"],
                        "lotSize": col_f(parts, "LotSize") or rec["lotSize"],
                        "intendedRisk": col_f(parts, "IntendedRisk") or rec["intendedRisk"],
                        "actualRisk": col_f(parts, "ActualRisk") or rec["actualRisk"],
                    })
                elif stage == "ORDER_FILLED":
                    rec["entryTime"] = col_ts(parts, "FillTime") or col_ts(parts, "Timestamp") or rec["entryTime"]
                    rec["entryPrice"] = col_f(parts, "FillPrice") or rec["entryPrice"]
                elif stage == "MODIFICATION_BE":
                    mod_action = col(parts, "ModAction") or note
                    if "TP1" in mod_action:
                        rec["tp1Hit"] = True
                elif stage == "POSITION_CLOSED":
                    rec["exitTime"] = col_ts(parts, "CloseTime") or col_ts(parts, "Timestamp") or rec["exitTime"]
                    c_price = col_f(parts, "ClosePrice")
                    if c_price <= 0 and note:
                        m_px = re.search(r"@\s*([0-9]+\.[0-9]+)", note)
                        if m_px:
                            c_price = float(m_px.group(1))
                    if c_price > 0:
                        rec["exitPrice"] = c_price
                    if "TP2" in note:
                        rec["tp1Hit"] = True
                        rec["tp2Hit"] = True
                        rec["closeReason"] = "TP2"
                    elif "TP1" in note:
                        rec["tp1Hit"] = True
                        rec["closeReason"] = "TP1"
                    elif "stopped out" in note.lower():
                        rec["slHit"] = True
                        rec["closeReason"] = "SL"
    except Exception:
        pass

    return by_ticket


def build_confluences_list(trade: Dict[str, Any]) -> List[Dict[str, str]]:
    """Build structured human-readable confluences checklist for a trade."""
    digits = _digits_for_symbol(trade.get("symbol", ""))
    setup = trade.get("setup") or {}
    items: List[Dict[str, str]] = []

    bias = setup.get("bias") or ("BULLISH" if trade.get("direction") == "BUY" else "BEARISH")
    items.append({"name": "HTF Bias (M3 Waterfall)", "value": f"{bias} aligned"})

    ah = setup.get("asianHigh", 0.0)
    al = setup.get("asianLow", 0.0)
    if ah > 0 and al > 0:
        sweep_dir = "Discount sweep below Asian Low" if trade.get("direction") == "BUY" else "Premium sweep above Asian High"
        items.append({
            "name": "Asian Session Range",
            "value": f"{al:.{digits}f} - {ah:.{digits}f} ({sweep_dir})"
        })

    poi_type = setup.get("poiType") or setup.get("poiKind") or ""
    poi_tf = setup.get("poiTf") or ""
    tap_px = setup.get("tapPrice") or 0.0
    sw_ext = setup.get("sweepExtreme") or 0.0
    if poi_type or tap_px > 0:
        poi_desc = f"{poi_type} ({poi_tf})".strip() if poi_type else "HTF POI"
        if tap_px > 0:
            poi_desc += f" tapped @ {tap_px:.{digits}f}"
        if sw_ext > 0:
            poi_desc += f" | Sweep extreme {sw_ext:.{digits}f}"
        items.append({"name": "HTF Liquidity / POI Tap", "value": poi_desc})

    mss_tf = setup.get("mssTf") or ""
    disp = setup.get("dispBody") or 0.0
    if mss_tf:
        mss_desc = f"{mss_tf} Market Structure Shift"
        if disp > 0:
            mss_desc += f" (Disp body {disp:.{digits}f})"
        items.append({"name": "LTF Confirmation (MSS)", "value": mss_desc})

    f618 = setup.get("fib618") or 0.0
    f786 = setup.get("fib786") or 0.0
    f700 = setup.get("fib700") or 0.0
    if f618 > 0 and f786 > 0:
        items.append({
            "name": "Fibonacci OTE Pocket",
            "value": f"61.8% {f618:.{digits}f} | 70% {f700:.{digits}f} | 78.6% {f786:.{digits}f}"
        })

    pat_type = setup.get("patternType") or ""
    pat_tf = setup.get("patternTf") or ""
    if pat_type:
        items.append({
            "name": "Entry Execution Pattern",
            "value": f"{pat_type} ({pat_tf}) limit @ {_fmt_price(trade.get('entry'), digits)}"
        })

    tp1 = trade.get("tp1") or 0.0
    tp2 = trade.get("tp2") or 0.0
    sl = trade.get("sl") or 0.0
    act_risk = setup.get("actualRisk") or 0.0
    risk_txt = f"SL {_fmt_price(sl, digits)} | TP1 {_fmt_price(tp1, digits)} | TP2 {_fmt_price(tp2, digits)}"
    if act_risk > 0:
        risk_txt += f" | Risk ${act_risk:.2f}"
    items.append({"name": "Targets & Risk Plan", "value": risk_txt})

    return items


def format_text_report(trade: Dict[str, Any]) -> str:
    """Plain text / Telegram caption report of the trade setup and confluences."""
    digits = _digits_for_symbol(trade.get("symbol", ""))
    symbol = trade.get("symbol", "UNKNOWN")
    side = trade.get("direction", "BUY")
    ticket = trade.get("ticket", 0)
    status = trade.get("status", "OPEN")
    target_lbl = trade.get("targetStatus") or status
    pnl = float(trade.get("pnl") or 0.0)
    pnl_sign = "+" if pnl >= 0 else ""

    lines = [
        f"LiquiditySweep Trade Report | #{ticket}",
        f"{symbol} {side} | {target_lbl} | PnL: {pnl_sign}${pnl:.2f}",
        f"Entry: {_fmt_price(trade.get('entry'), digits)} ({_fmt_ts(trade.get('entryTime') or trade.get('time'))})",
    ]
    if trade.get("exitPrice") and float(trade.get("exitPrice")) > 0:
        lines.append(f"Exit: {_fmt_price(trade.get('exitPrice'), digits)} ({_fmt_ts(trade.get('exitTime'))})")
    lines.append(f"Lots: {float(trade.get('volume') or 0.0):.2f} | SL: {_fmt_price(trade.get('sl'), digits)} | TP1: {_fmt_price(trade.get('tp1'), digits)} | TP2: {_fmt_price(trade.get('tp2'), digits)}")
    lines.append("")
    lines.append("Setup & Confluences:")
    for c in build_confluences_list(trade):
        lines.append(f"- {c['name']}: {c['value']}")

    return "\n".join(lines)


def _select_candles_for_trade(db_path: str, symbol: str, entry_ts: int, exit_ts: int) -> Tuple[str, List[Dict[str, Any]]]:
    """Select the best timeframe candle series from SQLite covering the trade timestamps."""
    if not db_path or not os.path.exists(db_path):
        return ("15M", [])

    conn = None
    try:
        conn = sqlite3.connect(f"file:{db_path}?mode=ro", uri=True, timeout=2.0)
        cur = conn.cursor()
        for tf in ("5M", "15M", "1H", "2H", "1M"):
            cur.execute(
                "SELECT time, open, high, low, close FROM candles WHERE symbol = ? AND timeframe = ? ORDER BY time ASC",
                (symbol, tf),
            )
            rows = cur.fetchall()
            if not rows:
                continue
            min_t, max_t = rows[0][0], rows[-1][0]
            if entry_ts > 0 and min_t <= entry_ts <= max_t + 3600:
                candles = [{"time": r[0], "open": r[1], "high": r[2], "low": r[3], "close": r[4]} for r in rows]
                return (tf, candles[-90:])
        # Fallback: latest 15M or 1H candles even if historical trade predates SQLite cache
        for tf in ("15M", "1H", "5M", "1M"):
            cur.execute(
                "SELECT time, open, high, low, close FROM candles WHERE symbol = ? AND timeframe = ? ORDER BY time DESC LIMIT 80",
                (symbol, tf),
            )
            rows = cur.fetchall()
            if rows:
                rows.reverse()
                return (tf, [{"time": r[0], "open": r[1], "high": r[2], "low": r[3], "close": r[4]} for r in rows])
    except Exception:
        pass
    finally:
        if conn:
            conn.close()

    return ("15M", [])


def render_trade_screenshot(trade: Dict[str, Any], db_path: str, out_path: str) -> str:
    """
    Render a high-contrast 1200x720 dark-theme PNG trade report image with
    price chart (or structural trade ladder when historical candles rolled out)
    and full confluence checklist.
    """
    os.makedirs(os.path.dirname(out_path), exist_ok=True)

    W, H = 1200, 720
    img = Image.new("RGB", (W, H), C_BG)
    draw = ImageDraw.Draw(img)

    f_title = _load_font(20, mono=False)
    f_head = _load_font(15, mono=False)
    f_body = _load_font(13, mono=False)
    f_small = _load_font(11, mono=False)
    f_mono = _load_font(13, mono=True)
    f_mono_sm = _load_font(11, mono=True)

    symbol = trade.get("symbol", "EURUSD")
    digits = _digits_for_symbol(symbol)
    side = trade.get("direction", "BUY")
    ticket = trade.get("ticket", 0)
    status = trade.get("status", "OPEN")
    target_lbl = (trade.get("targetStatus") or status).upper()
    pnl = float(trade.get("pnl") or 0.0)
    entry = float(trade.get("entry") or 0.0)
    sl = float(trade.get("sl") or 0.0)
    tp1 = float(trade.get("tp1") or 0.0)
    tp2 = float(trade.get("tp2") or 0.0)
    exit_px = float(trade.get("exitPrice") or 0.0)
    entry_ts = int(trade.get("entryTime") or trade.get("time") or 0)
    exit_ts = int(trade.get("exitTime") or 0)
    setup = trade.get("setup") or {}

    # --- Header Bar (0..64) ---
    draw.rectangle([0, 0, W, 64], fill=C_PANEL)
    draw.line([0, 64, W, 64], fill=C_BORDER, width=1)

    draw.text((22, 14), f"{symbol}  {side}  |  Ticket #{ticket}", fill=C_TEXT, font=f_title)
    draw.text((22, 41), f"Opened: {_fmt_ts(entry_ts)}   |   Exit: {_fmt_ts(exit_ts) if exit_ts else 'Active'}", fill=C_MUTED, font=f_small)

    # Outcome & PnL badges on right
    outcome_col = C_BULL if (pnl > 0 or "TP" in target_lbl) else (C_BEAR if (pnl < 0 or "SL" in target_lbl) else C_ACCENT)
    pnl_str = f"{'+' if pnl >= 0 else ''}${pnl:.2f}"
    badge_txt = f"{target_lbl}  {pnl_str}"
    draw.rounded_rectangle([W - 290, 14, W - 20, 50], radius=6, fill=C_ELEVATED, outline=outcome_col, width=2)
    draw.text((W - 274, 24), badge_txt, fill=outcome_col, font=f_head)

    # --- Left Chart Area (18..768, 80..700) ---
    cx1, cy1, cx2, cy2 = 18, 80, 768, 700
    draw.rounded_rectangle([cx1, cy1, cx2, cy2], radius=8, fill=C_PANEL, outline=C_BORDER, width=1)

    tf, candles = _select_candles_for_trade(db_path, symbol, entry_ts, exit_ts)
    candles_cover_trade = (
        len(candles) >= 5
        and entry_ts > 0
        and candles[0]["time"] <= entry_ts <= candles[-1]["time"] + 3600
    )

    plot_x1, plot_y1, plot_x2, plot_y2 = cx1 + 16, cy1 + 42, cx2 - 96, cy2 - 34
    chart_title = f"Chart Snapshot ({tf})" if candles_cover_trade else "Trade Execution & Target Structure Map"
    draw.text((cx1 + 16, cy1 + 12), chart_title, fill=C_SEC, font=f_head)

    # Collect key prices to establish y-range cleanly
    key_prices = [p for p in [entry, sl, tp1, tp2, exit_px, setup.get("asianHigh", 0.0), setup.get("asianLow", 0.0)] if p and p > 0]
    if candles_cover_trade:
        for c in candles:
            key_prices.extend([c["high"], c["low"]])

    if not key_prices:
        key_prices = [1.0, 1.01]

    p_min = min(key_prices)
    p_max = max(key_prices)
    pad = max((p_max - p_min) * 0.14, 0.0001)
    p_low = p_min - pad
    p_high = p_max + pad

    def py(price: float) -> int:
        if p_high <= p_low:
            return (plot_y1 + plot_y2) // 2
        ratio = (price - p_low) / (p_high - p_low)
        return int(round(plot_y2 - ratio * (plot_y2 - plot_y1)))

    # Horizontal subtle grid
    for g in range(5):
        gy = plot_y1 + int((plot_y2 - plot_y1) * g / 4)
        gp = p_high - (p_high - p_low) * g / 4
        draw.line([plot_x1, gy, plot_x2, gy], fill=(28, 36, 48), width=1)
        draw.text((plot_x2 + 6, gy - 6), f"{gp:.{digits}f}", fill=C_MUTED, font=f_mono_sm)

    # Shaded Risk/Reward regions
    if entry > 0:
        ye = py(entry)
        if sl > 0:
            ys = py(sl)
            draw.rectangle([plot_x1, min(ye, ys), plot_x2, max(ye, ys)], fill=(45, 22, 28))
        if tp2 > 0:
            yt2 = py(tp2)
            draw.rectangle([plot_x1, min(ye, yt2), plot_x2, max(ye, yt2)], fill=(18, 42, 36))
        elif tp1 > 0:
            yt1 = py(tp1)
            draw.rectangle([plot_x1, min(ye, yt1), plot_x2, max(ye, yt1)], fill=(18, 42, 36))

    # Asian Range Band
    ah = float(setup.get("asianHigh") or 0.0)
    al = float(setup.get("asianLow") or 0.0)
    if ah > 0 and al > 0:
        yah, yal = py(ah), py(al)
        draw.line([plot_x1, yah, plot_x2, yah], fill=C_ACCENT, width=1)
        draw.line([plot_x1, yal, plot_x2, yal], fill=C_ACCENT, width=1)
        draw.text((plot_x1 + 6, yah - 14), f"Asian High {ah:.{digits}f}", fill=C_ACCENT, font=f_mono_sm)
        draw.text((plot_x1 + 6, yal + 3), f"Asian Low {al:.{digits}f}", fill=C_ACCENT, font=f_mono_sm)

    # Draw Candles if covering the trade
    entry_x = plot_x1 + int((plot_x2 - plot_x1) * 0.35)
    exit_x = plot_x1 + int((plot_x2 - plot_x1) * 0.78)
    if candles_cover_trade:
        n = len(candles)
        step = max(4.0, (plot_x2 - plot_x1) / max(n, 1))
        cw = max(2, int(step * 0.62))
        for idx, c in enumerate(candles):
            cx = int(plot_x1 + idx * step + step * 0.5)
            yo, yh, yl, yc = py(c["open"]), py(c["high"]), py(c["low"]), py(c["close"])
            col = C_BULL if c["close"] >= c["open"] else C_BEAR
            draw.line([cx, yh, cx, yl], fill=col, width=1)
            top_b, bot_b = min(yo, yc), max(yo, yc)
            if bot_b <= top_b:
                bot_b = top_b + 1
            draw.rectangle([cx - cw // 2, top_b, cx + cw // 2, bot_b], fill=col)

        def find_bar_x(ts: int, fallback: int) -> int:
            if ts <= 0:
                return fallback
            best_i = min(range(n), key=lambda k: abs(candles[k]["time"] - ts))
            return int(plot_x1 + best_i * step + step * 0.5)

        entry_x = find_bar_x(entry_ts, entry_x)
        if exit_ts > 0:
            exit_x = max(entry_x + 14, find_bar_x(exit_ts, exit_x))
    else:
        # Clean synthetic price-action path showing Sweep -> MSS -> Entry -> Exit
        sw = float(setup.get("sweepExtreme") or 0.0)
        if entry > 0:
            pts = []
            y_start = py(al if (side == "BUY" and al > 0) else (ah if ah > 0 else entry))
            y_sw = py(sw) if sw > 0 else py(entry)
            y_e = py(entry)
            y_ex = py(exit_px) if exit_px > 0 else y_e
            pts = [
                (plot_x1 + 30, y_start),
                (plot_x1 + 140, y_sw),
                (entry_x, y_e),
                (exit_x, y_ex),
            ]
            for i in range(len(pts) - 1):
                draw.line([pts[i], pts[i + 1]], fill=C_MUTED, width=2)
            draw.text((plot_x1 + 16, cy2 - 26), "Note: Older trade candles rolled out of 120-bar DB window; showing exact price levels.", fill=C_MUTED, font=f_small)

    # Horizontal Entry, SL, TP1, TP2 Lines & Right Tags
    def draw_level(price: float, label: str, col: Tuple[int, int, int]):
        if not price or price <= 0:
            return
        y = py(price)
        draw.line([plot_x1, y, plot_x2, y], fill=col, width=2)
        draw.rounded_rectangle([plot_x2 + 4, y - 10, cx2 - 6, y + 10], radius=3, fill=C_ELEVATED, outline=col, width=1)
        draw.text((plot_x2 + 8, y - 7), f"{label}", fill=col, font=f_mono_sm)

    draw_level(sl, f"SL {sl:.{digits}f}", C_BEAR)
    draw_level(tp1, f"TP1 {tp1:.{digits}f}", C_BULL)
    draw_level(tp2, f"TP2 {tp2:.{digits}f}", C_BULL)
    draw_level(entry, f"IN {entry:.{digits}f}", C_TEXT)

    # Entry & Exit Markers + Connector
    if entry > 0:
        ye = py(entry)
        draw.ellipse([entry_x - 6, ye - 6, entry_x + 6, ye + 6], fill=C_ACCENT, outline=C_TEXT, width=2)
        draw.rounded_rectangle([entry_x - 36, ye - 28, entry_x + 48, ye - 10], radius=3, fill=C_ELEVATED, outline=C_ACCENT, width=1)
        draw.text((entry_x - 30, ye - 25), f"ENTRY {side}", fill=C_TEXT, font=f_mono_sm)

        if exit_px > 0 and status == "CLOSED":
            yx = py(exit_px)
            ex_col = C_BULL if pnl >= 0 else C_BEAR
            draw.line([entry_x, ye, exit_x, yx], fill=ex_col, width=2)
            draw.ellipse([exit_x - 6, yx - 6, exit_x + 6, yx + 6], fill=ex_col, outline=C_TEXT, width=2)
            draw.rounded_rectangle([exit_x - 42, yx + 10, exit_x + 62, yx + 28], radius=3, fill=C_ELEVATED, outline=ex_col, width=1)
            draw.text((exit_x - 36, yx + 13), f"{target_lbl} {pnl_str}", fill=ex_col, font=f_mono_sm)

    # --- Right Confluence & Setup Report Card (784..1182, 80..700) ---
    rx1, ry1, rx2, ry2 = 784, 80, W - 18, 700
    draw.rounded_rectangle([rx1, ry1, rx2, ry2], radius=8, fill=C_PANEL, outline=C_BORDER, width=1)
    draw.text((rx1 + 16, ry1 + 14), "Setup & Confluence Checklist", fill=C_TEXT, font=f_head)
    draw.line([rx1 + 16, ry1 + 40, rx2 - 16, ry1 + 40], fill=C_BORDER, width=1)

    confluences = build_confluences_list(trade)
    cur_y = ry1 + 52
    for item in confluences:
        draw.rounded_rectangle([rx1 + 14, cur_y, rx2 - 14, cur_y + 62], radius=5, fill=C_ELEVATED, outline=C_BORDER, width=1)
        draw.text((rx1 + 24, cur_y + 8), item["name"], fill=C_ACCENT, font=f_small)
        val_txt = item["value"]
        # Wrap gently if long
        if len(val_txt) > 46:
            split_at = val_txt.rfind(" ", 0, 46)
            if split_at <= 0:
                split_at = 46
            draw.text((rx1 + 24, cur_y + 25), val_txt[:split_at], fill=C_TEXT, font=f_body)
            draw.text((rx1 + 24, cur_y + 42), val_txt[split_at:].strip(), fill=C_SEC, font=f_small)
        else:
            draw.text((rx1 + 24, cur_y + 28), val_txt, fill=C_TEXT, font=f_body)
        cur_y += 72

    # Footer note inside right panel
    draw.text((rx1 + 16, ry2 - 26), f"Generated {datetime.now(timezone.utc).strftime('%Y-%m-%d %H:%M UTC')}", fill=C_MUTED, font=f_small)

    img.save(out_path, format="PNG")
    return out_path


# ---------------------------------------------------------------------------
# Alert Configuration & Delivery (Telegram Bot API / Discord Webhook)
# ---------------------------------------------------------------------------
def load_alerts_config(config_path: str) -> Dict[str, Any]:
    cfg = {
        "enabled": False,
        "telegramBotToken": os.environ.get("TELEGRAM_BOT_TOKEN", ""),
        "telegramChatId": os.environ.get("TELEGRAM_CHAT_ID", ""),
        "discordWebhookUrl": os.environ.get("DISCORD_WEBHOOK_URL", ""),
        "notifyOnOpen": True,
        "notifyOnTP1": True,
        "notifyOnClose": True,
    }
    if os.path.exists(config_path):
        try:
            with open(config_path, "r", encoding="utf-8") as f:
                saved = json.load(f)
            if isinstance(saved, dict):
                cfg.update({k: v for k, v in saved.items() if v is not None})
        except Exception:
            pass
    if (cfg["telegramBotToken"] and cfg["telegramChatId"]) or cfg["discordWebhookUrl"]:
        if not os.path.exists(config_path):
            cfg["enabled"] = True
    return cfg


def save_alerts_config(config_path: str, updates: Dict[str, Any]) -> Dict[str, Any]:
    cur = load_alerts_config(config_path)
    for k in ("enabled", "telegramBotToken", "telegramChatId", "discordWebhookUrl", "notifyOnOpen", "notifyOnTP1", "notifyOnClose"):
        if k in updates and updates[k] is not None:
            # Keep existing secret if masked placeholder passed back
            if k in ("telegramBotToken", "discordWebhookUrl") and isinstance(updates[k], str) and updates[k].startswith("***"):
                continue
            cur[k] = updates[k]
    os.makedirs(os.path.dirname(config_path), exist_ok=True)
    with open(config_path, "w", encoding="utf-8") as f:
        json.dump(cur, f, indent=2)
    return cur


def mask_alerts_config(cfg: Dict[str, Any]) -> Dict[str, Any]:
    def _mask(s: str) -> str:
        if not s:
            return ""
        if len(s) <= 8:
            return "***"
        return "***" + s[-6:]

    return {
        "enabled": bool(cfg.get("enabled")),
        "telegramConfigured": bool(cfg.get("telegramBotToken") and cfg.get("telegramChatId")),
        "telegramBotTokenMasked": _mask(cfg.get("telegramBotToken", "")),
        "telegramChatId": cfg.get("telegramChatId", ""),
        "discordConfigured": bool(cfg.get("discordWebhookUrl")),
        "discordWebhookMasked": _mask(cfg.get("discordWebhookUrl", "")),
        "notifyOnOpen": bool(cfg.get("notifyOnOpen", True)),
        "notifyOnTP1": bool(cfg.get("notifyOnTP1", True)),
        "notifyOnClose": bool(cfg.get("notifyOnClose", True)),
    }


def _multipart_post(url: str, fields: Dict[str, str], file_field: str, file_path: str) -> Tuple[bool, str]:
    boundary = uuid.uuid4().hex
    body = bytearray()
    for name, val in fields.items():
        body.extend(f"--{boundary}\r\n".encode("utf-8"))
        body.extend(f'Content-Disposition: form-data; name="{name}"\r\n\r\n'.encode("utf-8"))
        body.extend(f"{val}\r\n".encode("utf-8"))

    filename = os.path.basename(file_path)
    ctype = mimetypes.guess_type(file_path)[0] or "image/png"
    with open(file_path, "rb") as f:
        file_bytes = f.read()

    body.extend(f"--{boundary}\r\n".encode("utf-8"))
    body.extend(f'Content-Disposition: form-data; name="{file_field}"; filename="{filename}"\r\n'.encode("utf-8"))
    body.extend(f"Content-Type: {ctype}\r\n\r\n".encode("utf-8"))
    body.extend(file_bytes)
    body.extend(f"\r\n--{boundary}--\r\n".encode("utf-8"))

    req = urllib.request.Request(
        url,
        data=bytes(body),
        headers={"Content-Type": f"multipart/form-data; boundary={boundary}", "User-Agent": "LiquiditySweep/2.4"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=15) as resp:
            return (200 <= resp.status < 300, f"HTTP {resp.status}")
    except urllib.error.HTTPError as e:
        return (False, f"HTTP {e.code}: {e.reason}")
    except Exception as e:
        return (False, str(e))


def dispatch_trade_report(trade: Dict[str, Any], image_path: str, cfg: Dict[str, Any]) -> Dict[str, Any]:
    """Send PNG screenshot + confluence report to configured Telegram / Discord targets."""
    caption = format_text_report(trade)
    results: Dict[str, Any] = {"sent": False, "channels": {}}

    tg_token = (cfg.get("telegramBotToken") or "").strip()
    tg_chat = (cfg.get("telegramChatId") or "").strip()
    if tg_token and tg_chat:
        ok, msg = _multipart_post(
            f"https://api.telegram.org/bot{tg_token}/sendPhoto",
            {"chat_id": tg_chat, "caption": caption[:1020]},
            "photo",
            image_path,
        )
        results["channels"]["telegram"] = {"ok": ok, "detail": msg}
        if ok:
            results["sent"] = True

    discord_url = (cfg.get("discordWebhookUrl") or "").strip()
    if discord_url:
        payload = json.dumps({"content": f"```\n{caption[:1900]}\n```"})
        ok, msg = _multipart_post(
            discord_url,
            {"payload_json": payload},
            "file",
            image_path,
        )
        results["channels"]["discord"] = {"ok": ok, "detail": msg}
        if ok:
            results["sent"] = True

    if not results["channels"]:
        results["error"] = "No Telegram or Discord credentials configured."

    return results
