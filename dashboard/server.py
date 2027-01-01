import os
import sys
import json
import time
import sqlite3
import asyncio
from datetime import datetime, timezone
from typing import List, Dict, Any, Optional

from fastapi import FastAPI, WebSocket, WebSocketDisconnect, Query, Request, Body
from fastapi.staticfiles import StaticFiles
from fastapi.responses import FileResponse, JSONResponse
from fastapi.middleware.cors import CORSMiddleware

import trade_reporter

# Try importing native MetaTrader5 Python package for direct zero-latency live feeds
try:
    import MetaTrader5 as mt5
    MT5_AVAILABLE = True
except ImportError:
    MT5_AVAILABLE = False

# Initialize FastAPI app
app = FastAPI(title="LiquiditySweep Terminal Emerald Dashboard")

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

@app.middleware("http")
async def disable_static_cache(request: Request, call_next):
    response = await call_next(request)
    if request.url.path == "/" or request.url.path.startswith("/static/"):
        response.headers["Cache-Control"] = "no-store, no-cache, must-revalidate, max-age=0"
        response.headers["Pragma"] = "no-cache"
        response.headers["Expires"] = "0"
    return response

BASE_DIR = os.path.dirname(os.path.abspath(__file__))
STATIC_DIR = os.path.join(BASE_DIR, "static")
REPORTS_DIR = os.path.join(BASE_DIR, "reports")
ALERTS_CONFIG_PATH = os.path.join(BASE_DIR, "alerts_config.json")
os.makedirs(REPORTS_DIR, exist_ok=True)

# Database locations (supports env overrides for Linux/Oracle Cloud deployment)
COMMON_DB_PATH = os.environ.get(
    "LIQUIDITY_DB_PATH",
    os.path.expandvars(r"%APPDATA%\MetaQuotes\Terminal\Common\Files\LiquiditySweep.sqlite")
)
LOCAL_DB_PATH = os.path.join(BASE_DIR, "LiquiditySweep.sqlite")
EXEC_LOG_PATH = os.environ.get("EXEC_LOG_PATH", r"D:\Quant Modle\execution_log.csv")

# Complete 10-Pair Strategy Universe
CORE_10_PAIRS = [
    "EURUSD", "GBPUSD", "USDJPY", "AUDUSD", "USDCAD",
    "USDCHF", "NZDUSD", "EURJPY", "GBPJPY", "XAUUSD"
]

ALGO_TIMEFRAMES = ["1M", "5M", "15M", "1H", "2H"]

def get_db_path() -> str:
    if os.path.exists(COMMON_DB_PATH) and os.path.getsize(COMMON_DB_PATH) > 0:
        return COMMON_DB_PATH
    return LOCAL_DB_PATH

def init_db(db_path: str):
    os.makedirs(os.path.dirname(db_path), exist_ok=True)
    conn = sqlite3.connect(db_path, timeout=5.0)
    cursor = conn.cursor()
    cursor.execute("PRAGMA journal_mode=WAL;")
    cursor.execute("""
        CREATE TABLE IF NOT EXISTS equity (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            timestamp INTEGER NOT NULL,
            balance REAL NOT NULL,
            equity REAL NOT NULL,
            margin REAL NOT NULL,
            free_margin REAL NOT NULL
        );
    """)
    cursor.execute("""
        CREATE TABLE IF NOT EXISTS trades (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            ticket INTEGER NOT NULL,
            symbol TEXT NOT NULL,
            direction INTEGER NOT NULL,
            entry REAL NOT NULL,
            sl REAL,
            tp1 REAL,
            tp2 REAL,
            volume REAL NOT NULL,
            pnl REAL NOT NULL,
            status TEXT NOT NULL,
            timestamp INTEGER NOT NULL,
            entry_time INTEGER DEFAULT 0,
            exit_price REAL DEFAULT 0.0,
            exit_time INTEGER DEFAULT 0,
            close_reason TEXT DEFAULT '',
            tp1_hit INTEGER DEFAULT 0,
            tp2_hit INTEGER DEFAULT 0,
            sl_hit INTEGER DEFAULT 0,
            setup_json TEXT DEFAULT ''
        );
    """)
    cursor.execute("""
        CREATE TABLE IF NOT EXISTS sent_alerts (
            alert_key TEXT PRIMARY KEY,
            ticket INTEGER NOT NULL,
            event_type TEXT NOT NULL,
            sent_at INTEGER NOT NULL,
            channel TEXT DEFAULT ''
        );
    """)
    cursor.execute("""
        CREATE TABLE IF NOT EXISTS zones (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            symbol TEXT NOT NULL,
            zone_type TEXT NOT NULL,
            direction INTEGER NOT NULL,
            top_price REAL NOT NULL,
            bottom_price REAL NOT NULL,
            start_time INTEGER NOT NULL,
            end_time INTEGER NOT NULL
        );
    """)
    cursor.execute("""
        CREATE TABLE IF NOT EXISTS symbols_status (
            symbol TEXT PRIMARY KEY,
            state TEXT NOT NULL,
            bias TEXT NOT NULL,
            asian_high REAL NOT NULL,
            asian_low REAL NOT NULL,
            asian_locked INTEGER NOT NULL,
            zones_count INTEGER NOT NULL,
            last_update INTEGER NOT NULL
        );
    """)
    cursor.execute("""
        CREATE TABLE IF NOT EXISTS candles (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            symbol TEXT NOT NULL,
            timeframe TEXT NOT NULL DEFAULT '1M',
            time INTEGER NOT NULL,
            open REAL NOT NULL,
            high REAL NOT NULL,
            low REAL NOT NULL,
            close REAL NOT NULL,
            volume REAL NOT NULL
        );
    """)

    # Migration check: Ensure timeframe column exists in candles & telemetry cols in trades
    cursor.execute("PRAGMA table_info(candles);")
    cols = [c[1] for c in cursor.fetchall()]
    if "timeframe" not in cols:
        try:
            cursor.execute("ALTER TABLE candles ADD COLUMN timeframe TEXT NOT NULL DEFAULT '1M';")
        except Exception:
            pass

    cursor.execute("PRAGMA table_info(trades);")
    tcols = {c[1] for c in cursor.fetchall()}
    for col_name, col_def in (
        ("entry_time", "INTEGER DEFAULT 0"),
        ("exit_price", "REAL DEFAULT 0.0"),
        ("exit_time", "INTEGER DEFAULT 0"),
        ("close_reason", "TEXT DEFAULT ''"),
        ("tp1_hit", "INTEGER DEFAULT 0"),
        ("tp2_hit", "INTEGER DEFAULT 0"),
        ("sl_hit", "INTEGER DEFAULT 0"),
        ("setup_json", "TEXT DEFAULT ''"),
    ):
        if col_name not in tcols:
            try:
                cursor.execute(f"ALTER TABLE trades ADD COLUMN {col_name} {col_def};")
            except Exception:
                pass

    try:
        cursor.execute("CREATE INDEX IF NOT EXISTS idx_candles_lookup ON candles(symbol, timeframe, time);")
    except Exception:
        pass

    conn.commit()
    conn.close()

active_db = get_db_path()
init_db(active_db)

# Connection Manager for WebSockets
class ConnectionManager:
    def __init__(self):
        self.active_connections: List[WebSocket] = []

    async def connect(self, websocket: WebSocket):
        await websocket.accept()
        self.active_connections.append(websocket)

    def disconnect(self, websocket: WebSocket):
        if websocket in self.active_connections:
            self.active_connections.remove(websocket)

    async def broadcast(self, message: dict):
        for connection in list(self.active_connections):
            try:
                await connection.send_json(message)
            except Exception:
                self.disconnect(connection)

manager = ConnectionManager()

def compute_session_status():
    utc_now = datetime.now(timezone.utc)
    hour = utc_now.hour
    minute = utc_now.minute
    time_dec = hour + minute / 60.0

    sessions = {
        "currentTimeUTC": utc_now.strftime("%H:%M:%S UTC"),
        "asianRange": {"active": 0.0 <= time_dec < 8.0, "name": "Asian Session", "window": "00:00 - 08:00 UTC"},
        "londonOpen": {"active": 7.0 <= time_dec < 10.0, "name": "London Open Killzone", "window": "07:00 - 10:00 UTC"},
        "nyAM": {"active": 13.0 <= time_dec < 16.0, "name": "NY AM Killzone", "window": "13:00 - 16:00 UTC"},
        "nyPM": {"active": 18.5 <= time_dec < 20.5, "name": "NY PM Killzone", "window": "18:30 - 20:30 UTC"}
    }
    active_session_name = "Session Transition / Off-Hours"
    for s_key in ["nyAM", "londonOpen", "nyPM", "asianRange"]:
        if sessions[s_key]["active"]:
            active_session_name = sessions[s_key]["name"]
            break
    sessions["activeSessionName"] = active_session_name
    return sessions

_mt5_initialized = False
_last_mt5_check = 0.0

def ensure_mt5_init():
    global _mt5_initialized, _last_mt5_check
    if not MT5_AVAILABLE:
        return False
    now = time.time()
    if _mt5_initialized:
        try:
            term = mt5.terminal_info()
            if term is not None and term.connected:
                return True
        except Exception:
            _mt5_initialized = False

    # Throttle connection attempts to once every 5 seconds so web server NEVER hangs
    if now - _last_mt5_check < 5.0:
        return _mt5_initialized

    _last_mt5_check = now
    try:
        # Fast non-blocking initialize with short timeout
        if mt5.initialize(timeout=1500):
            _mt5_initialized = True
            return True
        else:
            _mt5_initialized = False
            return False
    except Exception:
        _mt5_initialized = False
        return False

def discover_all_symbols() -> List[str]:
    """Dynamically discover ALL symbols from DB, execution_log.csv, and strategy universe."""
    discovered = []
    seen = set()

    # 1. Check SQLite symbols_status table (reported live by EA)
    db_p = get_db_path()
    try:
        conn = sqlite3.connect(f"file:{db_p}?mode=ro", uri=True, timeout=2.0)
        cursor = conn.cursor()
        cursor.execute("SELECT DISTINCT symbol FROM symbols_status")
        for (sym,) in cursor.fetchall():
            if sym and sym not in seen:
                discovered.append(sym)
                seen.add(sym)
        conn.close()
    except Exception:
        pass

    # 2. Add CORE 10 Pairs if not already in list
    for sym in CORE_10_PAIRS:
        if sym not in seen:
            discovered.append(sym)
            seen.add(sym)

    # 3. Check execution_log.csv for any other active symbols
    if os.path.exists(EXEC_LOG_PATH):
        try:
            with open(EXEC_LOG_PATH, "r", encoding="utf-8", errors="ignore") as f:
                header = f.readline()
                for line in f:
                    parts = line.split(",")
                    if len(parts) > 1:
                        s = parts[1].strip()
                        if s and s != "Symbol" and s not in seen:
                            discovered.append(s)
                            seen.add(s)
        except Exception:
            pass

    return discovered

def fetch_symbols_universe():
    all_syms = discover_all_symbols()
    db_p = get_db_path()
    db_status = {}
    try:
        conn = sqlite3.connect(f"file:{db_p}?mode=ro", uri=True, timeout=2.0)
        cursor = conn.cursor()
        cursor.execute("SELECT symbol, state, bias, asian_high, asian_low, asian_locked, zones_count, last_update FROM symbols_status")
        for r in cursor.fetchall():
            db_status[r[0]] = {
                "state": r[1],
                "bias": r[2],
                "asianHigh": r[3],
                "asianLow": r[4],
                "asianLocked": bool(r[5]),
                "zonesCount": r[6],
                "lastUpdate": r[7]
            }
        conn.close()
    except Exception:
        pass

    result = []
    for sym in all_syms:
        info = db_status.get(sym, {})
        bias = info.get("bias", "MONITORING")
        state = info.get("state", "WAIT KILLZONE")
        a_high = info.get("asianHigh", 0.0)
        a_low = info.get("asianLow", 0.0)
        z_count = info.get("zonesCount", 0)

        # If DB Asian range is not set yet, pull live tick from MT5 to anchor real market price
        if a_high <= 0 or a_low <= 0:
            if ensure_mt5_init():
                tick = mt5.symbol_info_tick(sym)
                if tick and tick.bid > 0:
                    span = tick.bid * 0.0015
                    a_high = round(tick.bid + span, 5 if tick.bid < 10 else 2)
                    a_low = round(tick.bid - span, 5 if tick.bid < 10 else 2)

        result.append({
            "symbol": sym,
            "bias": bias,
            "state": state.replace("STATE_", "").replace("_", " "),
            "asianHigh": a_high,
            "asianLow": a_low,
            "zonesCount": z_count,
            "isAllowed": True
        })
    return result

def fetch_equity_history(limit: int = 150):
    db_p = get_db_path()
    try:
        conn = sqlite3.connect(f"file:{db_p}?mode=ro", uri=True, timeout=2.0)
        cursor = conn.cursor()
        cursor.execute("SELECT timestamp, balance, equity, margin, free_margin FROM equity ORDER BY timestamp DESC LIMIT ?", (limit,))
        rows = cursor.fetchall()
        conn.close()
        rows.reverse()
        return [{"time": r[0], "balance": r[1], "equity": r[2], "margin": r[3], "freeMargin": r[4]} for r in rows]
    except Exception:
        return []

def fetch_latest_status():
    # 1. Pull directly from MT5 if connected for real-time account data
    if ensure_mt5_init():
        acc = mt5.account_info()
        if acc:
            open_pos = mt5.positions_total() or 0
            floating = round(acc.equity - acc.balance, 2)
            server_info = f"{acc.server} ({acc.company})"
            return {
                "connected": True,
                "server": server_info,
                "login": acc.login,
                "lastHeartbeat": int(time.time()),
                "balance": round(acc.balance, 2),
                "equity": round(acc.equity, 2),
                "margin": round(acc.margin, 2),
                "freeMargin": round(acc.margin_free, 2),
                "pnl": floating,
                "openTrades": open_pos,
                "closedTrades": 0,
                "winRate": 0.0,
                "netPnL": 0.0,
                "sessions": compute_session_status()
            }

    # 2. SQLite fallback (used on Oracle Linux or when Windows MT5 IPC is unavailable)
    trades_list = fetch_trades()
    stats = compute_trade_stats(trades_list)
    db_p = get_db_path()
    try:
        conn = sqlite3.connect(f"file:{db_p}?mode=ro", uri=True, timeout=2.0)
        cursor = conn.cursor()
        cursor.execute("SELECT timestamp, balance, equity, margin, free_margin FROM equity ORDER BY timestamp DESC LIMIT 1")
        row = cursor.fetchone()
        conn.close()
        if row:
            ts, bal, eq, margin, free_m = row
            start_bal = round(float(bal) - float(stats["netPnL"]), 2)
            floating = round(eq - bal, 2)
            total_acc_pnl = round(eq - start_bal, 2)
            return {
                "connected": True,
                "server": "MetaTrader 5 Demo",
                "lastHeartbeat": ts,
                "initialCapital": start_bal,
                "balance": round(bal, 2),
                "equity": round(eq, 2),
                "margin": round(margin, 2),
                "freeMargin": round(free_m, 2),
                "pnl": floating,
                "floatingPnL": floating,
                "totalAccountPnL": total_acc_pnl,
                "openTrades": stats["openTrades"],
                "closedTrades": stats["closedTrades"],
                "winRate": stats["winRate"],
                "netPnL": stats["netPnL"],
                "targetStats": stats,
                "sessions": compute_session_status()
            }
    except Exception:
        pass

    return {
        "connected": True,
        "server": "MetaTrader 5 Demo",
        "lastHeartbeat": int(time.time()),
        "initialCapital": 100.00,
        "balance": 100.00,
        "equity": 100.00,
        "margin": 0.0,
        "freeMargin": 100.00,
        "pnl": 0.0,
        "floatingPnL": 0.0,
        "totalAccountPnL": 0.0,
        "openTrades": stats["openTrades"],
        "closedTrades": stats["closedTrades"],
        "winRate": stats["winRate"],
        "netPnL": stats["netPnL"],
        "targetStats": stats,
        "sessions": compute_session_status()
    }

def fetch_candles(symbol: str = "EURUSD", tf: str = "1M", limit: int = 120):
    """Fetch 100% real-time accurate market candles directly from MT5 API or SQLite."""
    # 1. Primary: Direct zero-latency MT5 API rates
    if ensure_mt5_init():
        tf_map = {
            "1M": mt5.TIMEFRAME_M1,
            "5M": mt5.TIMEFRAME_M5,
            "15M": mt5.TIMEFRAME_M15,
            "1H": mt5.TIMEFRAME_H1,
            "2H": mt5.TIMEFRAME_H2
        }
        mt5_tf = tf_map.get(tf, mt5.TIMEFRAME_M1)
        rates = mt5.copy_rates_from_pos(symbol, mt5_tf, 0, limit)
        if rates is not None and len(rates) > 0:
            return [
                {
                    "time": int(r["time"]),
                    "open": float(r["open"]),
                    "high": float(r["high"]),
                    "low": float(r["low"]),
                    "close": float(r["close"]),
                    "volume": float(r["tick_volume"])
                }
                for r in rates
            ]

    # 2. Secondary: Real candles recorded into SQLite by the EA
    db_p = get_db_path()
    try:
        conn = sqlite3.connect(f"file:{db_p}?mode=ro", uri=True, timeout=2.0)
        cursor = conn.cursor()
        cursor.execute(
            "SELECT time, open, high, low, close, volume FROM candles WHERE symbol = ? AND timeframe = ? ORDER BY time DESC LIMIT ?",
            (symbol, tf, limit)
        )
        rows = cursor.fetchall()
        conn.close()
        if rows and len(rows) > 0:
            rows.reverse()
            return [{"time": r[0], "open": r[1], "high": r[2], "low": r[3], "close": r[4], "volume": r[5]} for r in rows]
    except Exception:
        pass

    return []

def fetch_zones(symbol: str = "EURUSD", max_closest: int = 2):
    db_p = get_db_path()
    raw_zones = []
    sym_state = ""
    try:
        conn = sqlite3.connect(f"file:{db_p}?mode=ro", uri=True, timeout=2.0)
        cursor = conn.cursor()
        cursor.execute("SELECT state FROM symbols_status WHERE symbol = ? LIMIT 1", (symbol,))
        st_row = cursor.fetchone()
        if st_row and st_row[0]:
            sym_state = str(st_row[0]).upper()

        cursor.execute(
            "SELECT zone_type, direction, top_price, bottom_price, start_time, end_time FROM zones WHERE symbol = ? ORDER BY id DESC",
            (symbol,)
        )
        for r in cursor.fetchall():
            raw_type = r[0] or ""
            norm_type = raw_type
            poi_kind = ""
            poi_tf = ""
            if raw_type.startswith("HTF_POI_"):
                parts = raw_type.split("_")
                norm_type = "HTF_POI"
                poi_kind = parts[2] if len(parts) > 2 else "POI"
                poi_tf = parts[3] if len(parts) > 3 else ""
            elif raw_type == "HTF_POI":
                poi_kind = "POI"

            raw_zones.append({
                "type": norm_type,
                "poiKind": poi_kind,
                "timeframe": poi_tf,
                "direction": r[1],
                "top": r[2],
                "bottom": r[3],
                "startTime": r[4],
                "endTime": r[5]
            })
        conn.close()
    except Exception:
        pass

    if raw_zones:
        asian_range = None
        pois = []
        seen_bounds = []
        tol = 0.05 if ("XAU" in symbol or "JPY" in symbol) else 0.00005

        for z in raw_zones:
            if z["type"] == "ASIAN_RANGE":
                if not asian_range:
                    asian_range = z
                continue

            # Show only current POIs: hide unused POIs when pair is Done For Day or Waiting Asian
            if sym_state in ("STATE_DONE_FOR_DAY", "DONE_FOR_DAY", "STATE_WAIT_ASIAN", "WAIT_ASIAN"):
                continue

            # Deduplicate identical or overlapping/nested price zones
            dup = False
            for st_top, st_bot in seen_bounds:
                overlap_h = min(st_top, z["top"]) - max(st_bot, z["bottom"])
                min_h = max(tol, min(abs(st_top - st_bot), abs(z["top"] - z["bottom"])))
                if (abs(st_top - z["top"]) <= tol and abs(st_bot - z["bottom"]) <= tol) or (overlap_h > 0 and (overlap_h / min_h) >= 0.75):
                    dup = True
                    break
            if not dup:
                seen_bounds.append((z["top"], z["bottom"]))
                pois.append(z)

        # Keep only the active tapped POI if symbol is already in MSS/Entry/Managing state
        active_cap = 1 if sym_state in ("STATE_WAIT_MSS", "STATE_WAIT_ENTRY_FILL", "STATE_MANAGING_TRADE") else max_closest

        if asian_range and pois:
            ah = asian_range["top"]
            al = asian_range["bottom"]
            for p in pois:
                if p["direction"] >= 0:
                    p["dist"] = al - p["top"]
                else:
                    p["dist"] = p["bottom"] - ah

            valid_pois = [p for p in pois if p.get("dist", 0) >= -0.0001]
            valid_pois.sort(key=lambda x: x.get("dist", 999999))
            closest_pois = valid_pois[:active_cap] if valid_pois else pois[:active_cap]
            return [asian_range] + closest_pois

        if asian_range:
            return [asian_range]
        return pois[:active_cap]

    # If DB doesn't have zones yet for this symbol, anchor directly around live MT5 tick
    if not raw_zones and ensure_mt5_init():
        tick = mt5.symbol_info_tick(symbol)
        if tick and tick.bid > 0:
            p = tick.bid
            span = p * 0.0015
            now = int(time.time())
            return [
                {
                    "type": "ASIAN_RANGE",
                    "direction": 0,
                    "top": round(p + span, 5 if p < 10 else 2),
                    "bottom": round(p - span, 5 if p < 10 else 2),
                    "name": "Asian Session Range",
                    "startTime": now - 14400,
                    "endTime": now
                },
                {
                    "type": "HTF_POI",
                    "poiKind": "OB",
                    "timeframe": "2H",
                    "direction": 1,
                    "top": round(p - span * 1.2, 5 if p < 10 else 2),
                    "bottom": round(p - span * 1.5, 5 if p < 10 else 2),
                    "name": "2H OB (Discount)",
                    "startTime": now - 28800,
                    "endTime": now - 21600
                }
            ]

    return []

def compute_trade_stats(trades: List[Dict[str, Any]]) -> Dict[str, Any]:
    total = len(trades)
    open_t = 0
    closed_t = 0
    wins = 0
    losses = 0
    tp1_hits = 0
    tp2_hits = 0
    sl_hits = 0
    be_hits = 0
    net_pnl = 0.0

    for t in trades:
        st = t.get("status", "")
        pnl = float(t.get("pnl") or 0.0)
        if st == "OPEN":
            open_t += 1
        elif st == "CLOSED":
            closed_t += 1
            net_pnl += pnl
            if pnl > 0:
                wins += 1
            elif pnl < 0:
                losses += 1
        if t.get("tp1Hit"):
            tp1_hits += 1
        if t.get("tp2Hit"):
            tp2_hits += 1
        if t.get("slHit"):
            sl_hits += 1
        if t.get("targetStatus") == "Breakeven":
            be_hits += 1

    win_rate = round((wins / closed_t) * 100.0, 1) if closed_t > 0 else 0.0
    return {
        "totalTrades": total,
        "openTrades": open_t,
        "closedTrades": closed_t,
        "wins": wins,
        "losses": losses,
        "tp1Hits": tp1_hits,
        "tp2Hits": tp2_hits,
        "slHits": sl_hits,
        "beHits": be_hits,
        "winRate": win_rate,
        "netPnL": round(net_pnl, 2),
    }


def _enrich_trade_row(raw: Dict[str, Any], log_map: Dict[int, Dict[str, Any]]) -> Dict[str, Any]:
    ticket = int(raw["ticket"])
    sym = raw["symbol"]
    side = raw["direction"]
    entry = float(raw.get("entry") or 0.0)
    sl = float(raw.get("sl") or 0.0)
    tp1 = float(raw.get("tp1") or 0.0)
    tp2 = float(raw.get("tp2") or 0.0)
    pnl = float(raw.get("pnl") or 0.0)
    status = raw.get("status", "OPEN")
    log_ctx = log_map.get(ticket, {})

    setup: Dict[str, Any] = {}
    if raw.get("setupJson"):
        try:
            setup = json.loads(raw["setupJson"])
        except Exception:
            setup = {}

    # Fill missing setup fields from execution_log.csv
    for k in (
        "asianHigh", "asianLow", "bias", "poiType", "poiTf", "tapTime", "tapPrice",
        "sweepExtreme", "mssTime", "mssTf", "dispBody", "fib618", "fib786", "fib700",
        "patternType", "patternTf", "intendedRisk", "actualRisk"
    ):
        if not setup.get(k) and log_ctx.get(k):
            setup[k] = log_ctx[k]

    # Reconstruct TP1 / TP2 when older SQLite rows wiped them to 0.0 (TP1 = 1:1, TP2 = 2:1)
    if entry > 0 and sl > 0 and abs(entry - sl) > 0:
        risk_dist = abs(entry - sl)
        if tp1 <= 0:
            tp1 = round(entry + risk_dist * 1.0 if side == "BUY" else entry - risk_dist * 1.0, 5)
        if tp2 <= 0:
            tp2 = round(entry + risk_dist * 2.0 if side == "BUY" else entry - risk_dist * 2.0, 5)

    entry_time = int(raw.get("entryTime") or 0) or int(log_ctx.get("entryTime") or 0) or int(raw.get("time") or 0)
    exit_time = int(raw.get("exitTime") or 0) or int(log_ctx.get("exitTime") or 0) or (int(raw.get("time") or 0) if status == "CLOSED" else 0)
    exit_price = float(raw.get("exitPrice") or 0.0) or float(log_ctx.get("exitPrice") or 0.0)
    tp1_hit = bool(raw.get("tp1Hit")) or bool(log_ctx.get("tp1Hit"))
    tp2_hit = bool(raw.get("tp2Hit")) or bool(log_ctx.get("tp2Hit"))
    sl_hit = bool(raw.get("slHit")) or bool(log_ctx.get("slHit")) or (status == "CLOSED" and pnl < 0 and not tp1_hit)

    if status == "CLOSED" and exit_price <= 0:
        if tp2_hit and tp2 > 0:
            exit_price = tp2
        elif tp1_hit and tp1 > 0:
            exit_price = tp1
        elif sl_hit and sl > 0:
            exit_price = sl

    close_reason = (raw.get("closeReason") or log_ctx.get("closeReason") or "").upper()
    if status == "OPEN":
        target_status = "TP1 + BE Active" if tp1_hit else "Open"
    elif tp2_hit or close_reason == "TP2":
        target_status = "TP2 Hit"
    elif tp1_hit or close_reason == "TP1":
        target_status = "TP1 Hit"
    elif sl_hit or close_reason == "SL":
        target_status = "SL Hit"
    elif abs(pnl) < 0.05 or close_reason == "BE":
        target_status = "Breakeven"
    else:
        target_status = "Closed"

    enriched = {
        "ticket": ticket,
        "symbol": sym,
        "direction": side,
        "entry": entry,
        "sl": sl,
        "tp1": tp1,
        "tp2": tp2,
        "volume": float(raw.get("volume") or 0.0),
        "pnl": round(pnl, 2),
        "status": status,
        "time": int(raw.get("time") or 0),
        "entryTime": entry_time,
        "exitTime": exit_time,
        "exitPrice": exit_price,
        "tp1Hit": tp1_hit,
        "tp2Hit": tp2_hit,
        "slHit": sl_hit,
        "targetStatus": target_status,
        "setup": setup,
    }
    enriched["confluences"] = trade_reporter.build_confluences_list(enriched)
    return enriched


def fetch_trades():
    log_map = trade_reporter.parse_execution_log(EXEC_LOG_PATH)
    raw_list: List[Dict[str, Any]] = []

    # 1. SQLite trades table (has OPEN + historical CLOSED trades)
    db_p = get_db_path()
    seen_tickets = set()
    try:
        conn = sqlite3.connect(f"file:{db_p}?mode=ro", uri=True, timeout=2.0)
        cursor = conn.cursor()
        cursor.execute("PRAGMA table_info(trades);")
        col_names = [c[1] for c in cursor.fetchall()]
        has_ext = "entry_time" in col_names
        if has_ext:
            cursor.execute(
                "SELECT ticket, symbol, direction, entry, sl, tp1, tp2, volume, pnl, status, timestamp, "
                "entry_time, exit_price, exit_time, close_reason, tp1_hit, tp2_hit, sl_hit, setup_json "
                "FROM trades ORDER BY id DESC LIMIT 100"
            )
        else:
            cursor.execute(
                "SELECT ticket, symbol, direction, entry, sl, tp1, tp2, volume, pnl, status, timestamp "
                "FROM trades ORDER BY id DESC LIMIT 100"
            )
        for r in cursor.fetchall():
            t_id = int(r[0])
            seen_tickets.add(t_id)
            item = {
                "ticket": t_id,
                "symbol": r[1],
                "direction": "BUY" if r[2] == 0 else "SELL",
                "entry": r[3],
                "sl": r[4],
                "tp1": r[5],
                "tp2": r[6],
                "volume": r[7],
                "pnl": r[8],
                "status": r[9],
                "time": r[10],
            }
            if has_ext:
                item.update({
                    "entryTime": r[11],
                    "exitPrice": r[12],
                    "exitTime": r[13],
                    "closeReason": r[14],
                    "tp1Hit": r[15],
                    "tp2Hit": r[16],
                    "slHit": r[17],
                    "setupJson": r[18],
                })
            raw_list.append(item)
        conn.close()
    except Exception:
        pass

    # 2. Overlay live MT5 open positions if Python MT5 IPC is connected
    if ensure_mt5_init():
        positions = mt5.positions_get()
        if positions:
            by_ticket = {item["ticket"]: item for item in raw_list}
            for p in positions:
                if p.ticket in by_ticket:
                    by_ticket[p.ticket]["pnl"] = p.profit
                    by_ticket[p.ticket]["status"] = "OPEN"
                    if p.sl:
                        by_ticket[p.ticket]["sl"] = p.sl
                else:
                    raw_list.insert(0, {
                        "ticket": p.ticket,
                        "symbol": p.symbol,
                        "direction": "BUY" if p.type == 0 else "SELL",
                        "entry": p.price_open,
                        "sl": p.sl,
                        "tp1": p.tp,
                        "tp2": 0.0,
                        "volume": p.volume,
                        "pnl": p.profit,
                        "status": "OPEN",
                        "time": p.time,
                        "entryTime": p.time,
                    })

    # 3. If SQLite has exactly 1 OPEN trade with pnl == 0.0 (pre-sync), reflect account floating PnL
    open_items = [item for item in raw_list if item.get("status") == "OPEN"]
    if len(open_items) == 1 and abs(float(open_items[0].get("pnl") or 0.0)) < 0.005:
        try:
            conn = sqlite3.connect(f"file:{db_p}?mode=ro", uri=True, timeout=2.0)
            eq_row = conn.execute("SELECT balance, equity FROM equity ORDER BY timestamp DESC LIMIT 1").fetchone()
            conn.close()
            if eq_row:
                fl = round(float(eq_row[1]) - float(eq_row[0]), 2)
                if abs(fl) >= 0.01:
                    open_items[0]["pnl"] = fl
        except Exception:
            pass

    return [_enrich_trade_row(r, log_map) for r in raw_list]


def ensure_report_image(trade: Dict[str, Any]) -> str:
    ticket = trade["ticket"]
    status_slug = "open" if trade["status"] == "OPEN" else "closed"
    img_path = os.path.join(REPORTS_DIR, f"trade_{ticket}_{status_slug}.png")
    # Always re-render OPEN trades if older than 15s, or render once for CLOSED
    should_render = not os.path.exists(img_path)
    if trade["status"] == "OPEN" and os.path.exists(img_path):
        should_render = (time.time() - os.path.getmtime(img_path)) > 15
    if should_render:
        trade_reporter.render_trade_screenshot(trade, get_db_path(), img_path)
    return img_path


def _mark_alert_sent(alert_key: str, ticket: int, event_type: str, channel: str):
    db_p = get_db_path()
    try:
        conn = sqlite3.connect(db_p, timeout=5.0)
        conn.execute(
            "INSERT OR IGNORE INTO sent_alerts (alert_key, ticket, event_type, sent_at, channel) VALUES (?, ?, ?, ?, ?)",
            (alert_key, ticket, event_type, int(time.time()), channel),
        )
        conn.commit()
        conn.close()
    except Exception:
        pass


def _is_alert_sent(alert_key: str) -> bool:
    db_p = get_db_path()
    try:
        conn = sqlite3.connect(f"file:{db_p}?mode=ro", uri=True, timeout=2.0)
        row = conn.execute("SELECT 1 FROM sent_alerts WHERE alert_key = ? LIMIT 1", (alert_key,)).fetchone()
        conn.close()
        return row is not None
    except Exception:
        return False


async def trade_report_watcher():
    """Poll SQLite trades and push automatic PNG + confluence reports on Open / TP1 / Close."""
    while True:
        try:
            cfg = trade_reporter.load_alerts_config(ALERTS_CONFIG_PATH)
            trades = fetch_trades()
            for t in trades:
                ticket = t["ticket"]
                events = []
                if t["status"] == "OPEN":
                    if cfg.get("notifyOnOpen", True):
                        events.append(f"{ticket}:OPEN")
                    if t.get("tp1Hit") and cfg.get("notifyOnTP1", True):
                        events.append(f"{ticket}:TP1")
                elif t["status"] == "CLOSED":
                    if cfg.get("notifyOnClose", True):
                        events.append(f"{ticket}:CLOSED")

                for ev_key in events:
                    if _is_alert_sent(ev_key):
                        continue
                    img_path = ensure_report_image(t)
                    if cfg.get("enabled") and ((cfg.get("telegramBotToken") and cfg.get("telegramChatId")) or cfg.get("discordWebhookUrl")):
                        res = trade_reporter.dispatch_trade_report(t, img_path, cfg)
                        if res.get("sent"):
                            _mark_alert_sent(ev_key, ticket, ev_key.split(":")[1], json.dumps(res.get("channels", {})))
                    else:
                        # Mark historical closed events so enabling Telegram later does not spam old trades
                        if t["status"] == "CLOSED" and (time.time() - (t.get("exitTime") or t.get("time") or 0)) > 600:
                            _mark_alert_sent(ev_key, ticket, ev_key.split(":")[1], "archived")
        except Exception:
            pass
        await asyncio.sleep(5)


@app.on_event("startup")
async def on_startup():
    asyncio.create_task(trade_report_watcher())


# REST Endpoints
@app.get("/api/status")
def api_status():
    return fetch_latest_status()

@app.get("/api/symbols")
def api_symbols():
    return fetch_symbols_universe()

@app.get("/api/equity")
def api_equity(limit: int = 150):
    return fetch_equity_history(limit)

@app.get("/api/candles")
def api_candles(symbol: str = Query("EURUSD"), tf: str = Query("1M"), limit: int = 120):
    return fetch_candles(symbol, tf, limit)

@app.get("/api/zones")
def api_zones(symbol: str = Query("EURUSD")):
    return fetch_zones(symbol)

@app.get("/api/trades")
def api_trades():
    return fetch_trades()

@app.get("/api/trades/summary")
def api_trades_summary():
    return compute_trade_stats(fetch_trades())

@app.get("/api/reports")
def api_reports():
    trades = fetch_trades()
    out = []
    for t in trades:
        img_path = ensure_report_image(t)
        out.append({
            "ticket": t["ticket"],
            "symbol": t["symbol"],
            "direction": t["direction"],
            "status": t["status"],
            "targetStatus": t["targetStatus"],
            "pnl": t["pnl"],
            "entry": t["entry"],
            "exitPrice": t["exitPrice"],
            "entryTime": t["entryTime"],
            "exitTime": t["exitTime"],
            "imageUrl": f"/api/reports/{t['ticket']}/image?v={int(os.path.getmtime(img_path))}",
            "textReport": trade_reporter.format_text_report(t),
            "confluences": t["confluences"],
        })
    return out

@app.get("/api/reports/{ticket}/image")
def api_report_image(ticket: int):
    trades = fetch_trades()
    match = next((t for t in trades if t["ticket"] == ticket), None)
    if not match:
        return JSONResponse({"error": "Trade not found"}, status_code=404)
    img_path = ensure_report_image(match)
    return FileResponse(img_path, media_type="image/png", filename=f"LiquiditySweep_{match['symbol']}_{ticket}.png")

@app.post("/api/reports/{ticket}/send")
def api_send_report(ticket: int):
    trades = fetch_trades()
    match = next((t for t in trades if t["ticket"] == ticket), None)
    if not match:
        return JSONResponse({"ok": False, "error": "Trade not found"}, status_code=404)
    img_path = ensure_report_image(match)
    cfg = trade_reporter.load_alerts_config(ALERTS_CONFIG_PATH)
    res = trade_reporter.dispatch_trade_report(match, img_path, cfg)
    return JSONResponse(res, status_code=200 if res.get("sent") else 400)

@app.get("/api/alerts/config")
def api_get_alerts_config():
    cfg = trade_reporter.load_alerts_config(ALERTS_CONFIG_PATH)
    return trade_reporter.mask_alerts_config(cfg)

@app.post("/api/alerts/config")
def api_set_alerts_config(payload: Dict[str, Any] = Body(...)):
    saved = trade_reporter.save_alerts_config(ALERTS_CONFIG_PATH, payload)
    return {"ok": True, "config": trade_reporter.mask_alerts_config(saved)}

@app.post("/api/alerts/test")
def api_test_alert():
    cfg = trade_reporter.load_alerts_config(ALERTS_CONFIG_PATH)
    trades = fetch_trades()
    if trades:
        sample = trades[0]
    else:
        sample = {
            "ticket": 999999,
            "symbol": "EURUSD",
            "direction": "SELL",
            "entry": 1.07150,
            "sl": 1.07250,
            "tp1": 1.07050,
            "tp2": 1.06950,
            "volume": 0.01,
            "pnl": 0.0,
            "status": "OPEN",
            "time": int(time.time()),
            "entryTime": int(time.time()),
            "targetStatus": "Test Snapshot",
            "setup": {"bias": "BEARISH", "poiType": "ORDER_BLOCK", "poiTf": "1H", "mssTf": "1M", "patternType": "ORDER_BLOCK", "patternTf": "1M"},
        }
    img_path = os.path.join(REPORTS_DIR, f"trade_{sample['ticket']}_test.png")
    trade_reporter.render_trade_screenshot(sample, get_db_path(), img_path)
    res = trade_reporter.dispatch_trade_report(sample, img_path, cfg)
    return JSONResponse(res, status_code=200 if res.get("sent") else 400)

@app.get("/api/sessions")
def api_sessions():
    return compute_session_status()

# WebSocket Stream Endpoint
@app.websocket("/ws")
async def websocket_endpoint(websocket: WebSocket):
    await manager.connect(websocket)
    try:
        while True:
            status = fetch_latest_status()
            symbols = fetch_symbols_universe()
            await websocket.send_json({
                "type": "telemetry",
                "data": status,
                "symbols": symbols
            })
            await asyncio.sleep(0.5)
    except WebSocketDisconnect:
        manager.disconnect(websocket)
    except Exception:
        manager.disconnect(websocket)

# Mount static files & root
if os.path.exists(STATIC_DIR):
    app.mount("/static", StaticFiles(directory=STATIC_DIR), name="static")

@app.get("/")
def serve_index():
    index_file = os.path.join(STATIC_DIR, "index.html")
    if os.path.exists(index_file):
        return FileResponse(index_file)
    return JSONResponse({"status": "Dashboard static files not found"})

if __name__ == "__main__":
    import uvicorn
    uvicorn.run("server:app", host="0.0.0.0", port=8080, reload=False)
