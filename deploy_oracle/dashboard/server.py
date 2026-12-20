import os
import sys
import json
import time
import sqlite3
import asyncio
from datetime import datetime, timezone
from typing import List, Dict, Any, Optional

from fastapi import FastAPI, WebSocket, WebSocketDisconnect, Query, Request
from fastapi.staticfiles import StaticFiles
from fastapi.responses import FileResponse, JSONResponse
from fastapi.middleware.cors import CORSMiddleware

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
            timestamp INTEGER NOT NULL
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

    # Migration check: Ensure timeframe column exists in candles
    cursor.execute("PRAGMA table_info(candles);")
    cols = [c[1] for c in cursor.fetchall()]
    if "timeframe" not in cols:
        try:
            cursor.execute("ALTER TABLE candles ADD COLUMN timeframe TEXT NOT NULL DEFAULT '1M';")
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
    db_p = get_db_path()
    try:
        conn = sqlite3.connect(f"file:{db_p}?mode=ro", uri=True, timeout=2.0)
        cursor = conn.cursor()
        cursor.execute("SELECT timestamp, balance, equity, margin, free_margin FROM equity ORDER BY timestamp DESC LIMIT 1")
        row = cursor.fetchone()

        open_trades = 0
        closed_trades = 0
        wins = 0
        net_pnl = 0.0
        try:
            cursor.execute("SELECT status, pnl FROM trades")
            for st, pnl_val in cursor.fetchall():
                if st == "OPEN":
                    open_trades += 1
                elif st == "CLOSED":
                    closed_trades += 1
                    p = float(pnl_val or 0.0)
                    net_pnl += p
                    if p > 0:
                        wins += 1
        except Exception:
            pass
        win_rate = round((wins / closed_trades) * 100.0, 1) if closed_trades > 0 else 0.0

        conn.close()
        if row:
            ts, bal, eq, margin, free_m = row
            return {
                "connected": True,
                "server": "MetaTrader 5 Demo",
                "lastHeartbeat": ts,
                "balance": bal,
                "equity": eq,
                "margin": margin,
                "freeMargin": free_m,
                "pnl": round(eq - bal, 2),
                "openTrades": open_trades,
                "closedTrades": closed_trades,
                "winRate": win_rate,
                "netPnL": round(net_pnl, 2),
                "sessions": compute_session_status()
            }
    except Exception:
        pass

    return {
        "connected": True,
        "server": "MetaTrader 5 Demo",
        "lastHeartbeat": int(time.time()),
        "balance": 100.00,
        "equity": 100.00,
        "margin": 0.0,
        "freeMargin": 100.00,
        "pnl": 0.0,
        "openTrades": 0,
        "closedTrades": 0,
        "winRate": 0.0,
        "netPnL": 0.0,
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
    try:
        conn = sqlite3.connect(f"file:{db_p}?mode=ro", uri=True, timeout=2.0)
        cursor = conn.cursor()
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
        # Separate Asian Range from POIs
        asian_range = None
        pois = []
        for z in raw_zones:
            if z["type"] == "ASIAN_RANGE" and not asian_range:
                asian_range = z
            elif z["type"] != "ASIAN_RANGE":
                pois.append(z)

        # Filter & Sort POIs strictly by proximity to the Asian range boundary
        if asian_range and pois:
            ah = asian_range["top"]
            al = asian_range["bottom"]
            for p in pois:
                if p["direction"] >= 0: # Bullish discount sweep below Asian Low
                    p["dist"] = al - p["top"]
                else: # Bearish premium sweep above Asian High
                    p["dist"] = p["bottom"] - ah

            # Keep only zones lying outside the Asian range (dist >= 0)
            valid_pois = [p for p in pois if p.get("dist", 0) >= -0.0001]
            valid_pois.sort(key=lambda x: x.get("dist", 999999))

            closest_pois = valid_pois[:max_closest] if valid_pois else pois[:max_closest]
            return [asian_range] + closest_pois

        return raw_zones[:max_closest + 1]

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

def fetch_trades():
    # 1. Pull directly from MT5 open positions
    if ensure_mt5_init():
        positions = mt5.positions_get()
        if positions:
            trades = []
            for p in positions:
                trades.append({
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
                    "time": p.time
                })
            return trades

    # 2. SQLite fallback
    db_p = get_db_path()
    try:
        conn = sqlite3.connect(f"file:{db_p}?mode=ro", uri=True, timeout=2.0)
        cursor = conn.cursor()
        cursor.execute(
            "SELECT ticket, symbol, direction, entry, sl, tp1, tp2, volume, pnl, status, timestamp FROM trades ORDER BY id DESC LIMIT 50"
        )
        rows = cursor.fetchall()
        conn.close()
        return [
            {
                "ticket": r[0],
                "symbol": r[1],
                "direction": "BUY" if r[2] == 0 else "SELL",
                "entry": r[3],
                "sl": r[4],
                "tp1": r[5],
                "tp2": r[6],
                "volume": r[7],
                "pnl": r[8],
                "status": r[9],
                "time": r[10]
            }
            for r in rows
        ]
    except Exception:
        return []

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
