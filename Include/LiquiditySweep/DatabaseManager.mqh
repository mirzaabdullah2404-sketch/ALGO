//+------------------------------------------------------------------+
//|                                              DatabaseManager.mqh |
//|           SQLite Persistence Engine for Terminal-Emerald Dashboard|
//|                                  Copyright 2026, Quant Developer |
//+------------------------------------------------------------------+
#property strict

#ifndef __DATABASE_MANAGER_MQH__
#define __DATABASE_MANAGER_MQH__

//--- Database Handle & Telemetry State
int      g_dbHandle            = INVALID_HANDLE;
double   g_lastLoggedBalance   = -1.0;
double   g_lastLoggedEquity    = -1.0;
double   g_lastLoggedMargin    = -1.0;
datetime g_lastEquityWriteTime = 0;
datetime g_lastEquityPruneTime = 0;

//+------------------------------------------------------------------+
//| Execute SQL Helper with Error Logging                            |
//+------------------------------------------------------------------+
bool DbExecChecked(const string sql, const string context)
{
   if(g_dbHandle == INVALID_HANDLE) return false;
   ResetLastError();
   if(!DatabaseExecute(g_dbHandle, sql))
   {
      PrintFormat("[DB ERROR] %s failed. Error: %d", context, GetLastError());
      return false;
   }
   return true;
}

//+------------------------------------------------------------------+
//| Transaction Helpers                                              |
//+------------------------------------------------------------------+
bool BeginDbTransaction()
{
   if(g_dbHandle == INVALID_HANDLE) return false;
   return DatabaseTransactionBegin(g_dbHandle);
}

bool CommitDbTransaction()
{
   if(g_dbHandle == INVALID_HANDLE) return false;
   return DatabaseTransactionCommit(g_dbHandle);
}

void RollbackDbTransaction()
{
   if(g_dbHandle == INVALID_HANDLE) return;
   DatabaseTransactionRollback(g_dbHandle);
}

//+------------------------------------------------------------------+
//| Initialize Database                                              |
//+------------------------------------------------------------------+
bool InitDatabase(string dbName = "LiquiditySweep.sqlite")
{
   // Prevent handle leak if InitDatabase is called more than once
   if(g_dbHandle != INVALID_HANDLE)
   {
      CloseDatabase();
   }

   ResetLastError();
   g_dbHandle = DatabaseOpen(dbName, DATABASE_OPEN_READWRITE | DATABASE_OPEN_CREATE | DATABASE_OPEN_COMMON);
   if(g_dbHandle == INVALID_HANDLE)
   {
      PrintFormat("[DB ERROR] Failed to open SQLite DB '%s' in Common\\Files. Error: %d", dbName, GetLastError());
      return false;
   }

   // Enable WAL mode, normal sync, and 5s busy timeout for concurrent dashboard reads
   if(!DbExecChecked("PRAGMA journal_mode=WAL;", "PRAGMA journal_mode") ||
      !DbExecChecked("PRAGMA synchronous=NORMAL;", "PRAGMA synchronous") ||
      !DbExecChecked("PRAGMA busy_timeout=5000;", "PRAGMA busy_timeout"))
   {
      CloseDatabase();
      return false;
   }

   // Table: equity stream
   string sqlEquity = "CREATE TABLE IF NOT EXISTS equity ("
                      "id INTEGER PRIMARY KEY AUTOINCREMENT,"
                      "timestamp INTEGER NOT NULL,"
                      "balance REAL NOT NULL,"
                      "equity REAL NOT NULL,"
                      "margin REAL NOT NULL,"
                      "free_margin REAL NOT NULL);";

   // Table: trades history & active tracking
   string sqlTrades = "CREATE TABLE IF NOT EXISTS trades ("
                      "id INTEGER PRIMARY KEY AUTOINCREMENT,"
                      "ticket INTEGER NOT NULL,"
                      "symbol TEXT NOT NULL,"
                      "direction INTEGER NOT NULL," // 0 = Buy, 1 = Sell
                      "entry REAL NOT NULL,"
                      "sl REAL,"
                      "tp1 REAL,"
                      "tp2 REAL,"
                      "volume REAL NOT NULL,"
                      "pnl REAL NOT NULL,"
                      "status TEXT NOT NULL,"       // OPEN, CLOSED
                      "timestamp INTEGER NOT NULL);";

   // Table: zones (Asian range, POI, FVG, Breakers)
   string sqlZones = "CREATE TABLE IF NOT EXISTS zones ("
                     "id INTEGER PRIMARY KEY AUTOINCREMENT,"
                     "symbol TEXT NOT NULL,"
                     "zone_type TEXT NOT NULL,"     // ASIAN, HTF_POI, FVG, BREAKER
                     "direction INTEGER NOT NULL,"  // 1 = Bullish, -1 = Bearish, 0 = Neutral
                     "top_price REAL NOT NULL,"
                     "bottom_price REAL NOT NULL,"
                     "start_time INTEGER NOT NULL,"
                     "end_time INTEGER NOT NULL);";

   // Table: symbols_status (for the monitored pairs universe)
   string sqlStatus = "CREATE TABLE IF NOT EXISTS symbols_status ("
                      "symbol TEXT PRIMARY KEY,"
                      "state TEXT NOT NULL,"
                      "bias TEXT NOT NULL,"
                      "asian_high REAL NOT NULL,"
                      "asian_low REAL NOT NULL,"
                      "asian_locked INTEGER NOT NULL,"
                      "zones_count INTEGER NOT NULL,"
                      "last_update INTEGER NOT NULL);";

   // Table: live recent candles with timeframe support
   string sqlCandles = "CREATE TABLE IF NOT EXISTS candles ("
                       "id INTEGER PRIMARY KEY AUTOINCREMENT,"
                       "symbol TEXT NOT NULL,"
                       "timeframe TEXT NOT NULL,"    // 1M, 5M, 15M, 1H, 2H
                       "time INTEGER NOT NULL,"
                       "open REAL NOT NULL,"
                       "high REAL NOT NULL,"
                       "low REAL NOT NULL,"
                       "close REAL NOT NULL,"
                       "volume REAL NOT NULL);";

   if(!DbExecChecked(sqlEquity, "CREATE TABLE equity") ||
      !DbExecChecked(sqlTrades, "CREATE TABLE trades") ||
      !DbExecChecked(sqlZones, "CREATE TABLE zones") ||
      !DbExecChecked(sqlStatus, "CREATE TABLE symbols_status") ||
      !DbExecChecked(sqlCandles, "CREATE TABLE candles") ||
      !DbExecChecked("CREATE INDEX IF NOT EXISTS idx_candles_lookup ON candles(symbol, timeframe, time);", "CREATE INDEX idx_candles_lookup") ||
      !DbExecChecked("CREATE INDEX IF NOT EXISTS idx_zones_symbol ON zones(symbol);", "CREATE INDEX idx_zones_symbol") ||
      !DbExecChecked("CREATE INDEX IF NOT EXISTS idx_equity_ts ON equity(timestamp);", "CREATE INDEX idx_equity_ts"))
   {
      CloseDatabase();
      return false;
   }

   g_lastLoggedBalance   = -1.0;
   g_lastLoggedEquity    = -1.0;
   g_lastLoggedMargin    = -1.0;
   g_lastEquityWriteTime = 0;
   g_lastEquityPruneTime = 0;

   PrintFormat("[DB READY] SQLite database opened successfully (Common\\Files\\%s).", dbName);
   return true;
}

//+------------------------------------------------------------------+
//| Log Equity Snapshot (Parameterized, Change-Throttled & Pruned)   |
//+------------------------------------------------------------------+
bool LogEquitySnapshot(bool forceWrite = false)
{
   if(g_dbHandle == INVALID_HANDLE) return false;

   datetime now = TimeCurrent();
   if(now == 0) return false;

   double balance    = AccountInfoDouble(ACCOUNT_BALANCE);
   double equity     = AccountInfoDouble(ACCOUNT_EQUITY);
   double margin     = AccountInfoDouble(ACCOUNT_MARGIN);
   double freeMargin = AccountInfoDouble(ACCOUNT_MARGIN_FREE);

   // Write immediately if values changed, forced, or >= 15s heartbeat elapsed
   bool changed = (MathAbs(balance - g_lastLoggedBalance) >= 0.01 ||
                   MathAbs(equity  - g_lastLoggedEquity)  >= 0.01 ||
                   MathAbs(margin  - g_lastLoggedMargin)  >= 0.01);
   if(!forceWrite && !changed && g_lastEquityWriteTime > 0 && (now - g_lastEquityWriteTime) < 15)
   {
      return true;
   }

   int req = DatabasePrepare(g_dbHandle,
                             "INSERT INTO equity (timestamp, balance, equity, margin, free_margin) "
                             "VALUES (?1, ?2, ?3, ?4, ?5);");
   if(req == INVALID_HANDLE)
   {
      PrintFormat("[DB ERROR] LogEquitySnapshot prepare failed. Error: %d", GetLastError());
      return false;
   }

   bool ok = DatabaseBind(req, 0, (long)now) &&
             DatabaseBind(req, 1, balance) &&
             DatabaseBind(req, 2, equity) &&
             DatabaseBind(req, 3, margin) &&
             DatabaseBind(req, 4, freeMargin);

   if(ok)
   {
      ResetLastError();
      DatabaseRead(req);
      int err = GetLastError();
      if(err != 0 && err != ERR_DATABASE_NO_MORE_DATA)
      {
         PrintFormat("[DB ERROR] LogEquitySnapshot execute failed. Error: %d", err);
         ok = false;
      }
   }
   DatabaseFinalize(req);

   if(ok)
   {
      g_lastLoggedBalance   = balance;
      g_lastLoggedEquity    = equity;
      g_lastLoggedMargin    = margin;
      g_lastEquityWriteTime = now;

      // Hourly prune of equity rows older than 7 days to prevent unbounded growth
      if(g_lastEquityPruneTime == 0 || (now - g_lastEquityPruneTime) >= 3600)
      {
         g_lastEquityPruneTime = now;
         int pruneReq = DatabasePrepare(g_dbHandle, "DELETE FROM equity WHERE timestamp < ?1;");
         if(pruneReq != INVALID_HANDLE)
         {
            if(DatabaseBind(pruneReq, 0, (long)(now - 7 * 86400)))
               DatabaseRead(pruneReq);
            DatabaseFinalize(pruneReq);
         }
      }
   }

   return ok;
}

//+------------------------------------------------------------------+
//| Log Trade Event (Parameterized)                                  |
//+------------------------------------------------------------------+
bool LogTradeEvent(ulong ticket, string symbol, int direction, double entry, double sl, double tp1, double tp2, double volume, double pnl, string status)
{
   if(g_dbHandle == INVALID_HANDLE) return false;
   if(symbol == NULL || symbol == "") return false;
   if(status == NULL || status == "") status = "OPEN";

   // Remove prior state row for this ticket so each trade has one clean up-to-date record
   int delReq = DatabasePrepare(g_dbHandle, "DELETE FROM trades WHERE ticket = ?1;");
   if(delReq != INVALID_HANDLE)
   {
      if(DatabaseBind(delReq, 0, (long)ticket))
         DatabaseRead(delReq);
      DatabaseFinalize(delReq);
   }

   datetime now = TimeCurrent();
   int req = DatabasePrepare(g_dbHandle,
                             "INSERT INTO trades (ticket, symbol, direction, entry, sl, tp1, tp2, volume, pnl, status, timestamp) "
                             "VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11);");
   if(req == INVALID_HANDLE)
   {
      PrintFormat("[DB ERROR] LogTradeEvent prepare failed. Error: %d", GetLastError());
      return false;
   }

   bool ok = DatabaseBind(req, 0, (long)ticket) &&
             DatabaseBind(req, 1, symbol) &&
             DatabaseBind(req, 2, direction) &&
             DatabaseBind(req, 3, entry) &&
             DatabaseBind(req, 4, sl) &&
             DatabaseBind(req, 5, tp1) &&
             DatabaseBind(req, 6, tp2) &&
             DatabaseBind(req, 7, volume) &&
             DatabaseBind(req, 8, pnl) &&
             DatabaseBind(req, 9, status) &&
             DatabaseBind(req, 10, (long)now);

   if(ok)
   {
      ResetLastError();
      DatabaseRead(req);
      int err = GetLastError();
      if(err != 0 && err != ERR_DATABASE_NO_MORE_DATA)
      {
         PrintFormat("[DB ERROR] LogTradeEvent execute failed. Error: %d", err);
         ok = false;
      }
   }
   DatabaseFinalize(req);
   return ok;
}

//+------------------------------------------------------------------+
//| Update Symbol Status Record (Parameterized)                      |
//+------------------------------------------------------------------+
bool LogSymbolStatus(string symbol, string state, string bias, double asianHigh, double asianLow, bool asianLocked, int zonesCount)
{
   if(g_dbHandle == INVALID_HANDLE) return false;
   if(symbol == NULL || symbol == "") return false;
   if(state == NULL || state == "") state = "UNKNOWN";
   if(bias == NULL || bias == "") bias = "NONE";

   datetime now = TimeCurrent();
   int req = DatabasePrepare(g_dbHandle,
                             "INSERT INTO symbols_status (symbol, state, bias, asian_high, asian_low, asian_locked, zones_count, last_update) "
                             "VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8) "
                             "ON CONFLICT(symbol) DO UPDATE SET "
                             "state = excluded.state, bias = excluded.bias, asian_high = excluded.asian_high, "
                             "asian_low = excluded.asian_low, asian_locked = excluded.asian_locked, "
                             "zones_count = excluded.zones_count, last_update = excluded.last_update;");
   if(req == INVALID_HANDLE)
   {
      PrintFormat("[DB ERROR] LogSymbolStatus prepare failed. Error: %d", GetLastError());
      return false;
   }

   bool ok = DatabaseBind(req, 0, symbol) &&
             DatabaseBind(req, 1, state) &&
             DatabaseBind(req, 2, bias) &&
             DatabaseBind(req, 3, asianHigh) &&
             DatabaseBind(req, 4, asianLow) &&
             DatabaseBind(req, 5, (asianLocked ? 1 : 0)) &&
             DatabaseBind(req, 6, zonesCount) &&
             DatabaseBind(req, 7, (long)now);

   if(ok)
   {
      ResetLastError();
      DatabaseRead(req);
      int err = GetLastError();
      if(err != 0 && err != ERR_DATABASE_NO_MORE_DATA)
      {
         PrintFormat("[DB ERROR] LogSymbolStatus execute failed. Error: %d", err);
         ok = false;
      }
   }
   DatabaseFinalize(req);
   return ok;
}

//+------------------------------------------------------------------+
//| Log Zone (Asian / POI / FVG / Breaker) (Parameterized)          |
//+------------------------------------------------------------------+
bool LogZoneEvent(string symbol, string zoneType, int direction, double topPrice, double bottomPrice, datetime startTime, datetime endTime)
{
   if(g_dbHandle == INVALID_HANDLE) return false;
   if(symbol == NULL || symbol == "") return false;
   if(zoneType == NULL || zoneType == "") zoneType = "POI";

   int req = DatabasePrepare(g_dbHandle,
                             "INSERT INTO zones (symbol, zone_type, direction, top_price, bottom_price, start_time, end_time) "
                             "VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7);");
   if(req == INVALID_HANDLE)
   {
      PrintFormat("[DB ERROR] LogZoneEvent prepare failed. Error: %d", GetLastError());
      return false;
   }

   bool ok = DatabaseBind(req, 0, symbol) &&
             DatabaseBind(req, 1, zoneType) &&
             DatabaseBind(req, 2, direction) &&
             DatabaseBind(req, 3, topPrice) &&
             DatabaseBind(req, 4, bottomPrice) &&
             DatabaseBind(req, 5, (long)startTime) &&
             DatabaseBind(req, 6, (long)endTime);

   if(ok)
   {
      ResetLastError();
      DatabaseRead(req);
      int err = GetLastError();
      if(err != 0 && err != ERR_DATABASE_NO_MORE_DATA)
      {
         PrintFormat("[DB ERROR] LogZoneEvent execute failed. Error: %d", err);
         ok = false;
      }
   }
   DatabaseFinalize(req);
   return ok;
}

//+------------------------------------------------------------------+
//| Clear Zones for Symbol Before Refresh (Parameterized)            |
//+------------------------------------------------------------------+
bool ClearZonesForSymbol(string symbol)
{
   if(g_dbHandle == INVALID_HANDLE) return false;

   int req = DatabasePrepare(g_dbHandle, "DELETE FROM zones WHERE symbol = ?1;");
   if(req == INVALID_HANDLE) return false;

   bool ok = DatabaseBind(req, 0, symbol);
   if(ok)
   {
      ResetLastError();
      DatabaseRead(req);
      int err = GetLastError();
      if(err != 0 && err != ERR_DATABASE_NO_MORE_DATA) ok = false;
   }
   DatabaseFinalize(req);
   return ok;
}

//+------------------------------------------------------------------+
//| Sync Recent Candles for Timeframe (Parameterized + Reused Stmt)  |
//| Caller should wrap multi-symbol sync in BeginDbTransaction()     |
//+------------------------------------------------------------------+
bool SyncRecentCandlesTF(string symbol, ENUM_TIMEFRAMES tf, string tfStr, int count = 80, bool manageTransaction = false)
{
   if(g_dbHandle == INVALID_HANDLE) return false;

   MqlRates rates[];
   ArraySetAsSeries(rates, true);
   int copied = CopyRates(symbol, tf, 0, count, rates);
   if(copied <= 0) return false;

   if(manageTransaction && !DatabaseTransactionBegin(g_dbHandle))
      return false;

   // Purge previous rows for this symbol & tf
   int delReq = DatabasePrepare(g_dbHandle, "DELETE FROM candles WHERE symbol = ?1 AND timeframe = ?2;");
   if(delReq == INVALID_HANDLE)
   {
      if(manageTransaction) DatabaseTransactionRollback(g_dbHandle);
      return false;
   }

   bool ok = DatabaseBind(delReq, 0, symbol) && DatabaseBind(delReq, 1, tfStr);
   if(ok)
   {
      ResetLastError();
      DatabaseRead(delReq);
      int err = GetLastError();
      if(err != 0 && err != ERR_DATABASE_NO_MORE_DATA) ok = false;
   }
   DatabaseFinalize(delReq);

   if(!ok)
   {
      if(manageTransaction) DatabaseTransactionRollback(g_dbHandle);
      return false;
   }

   // Prepare INSERT once and reuse across all bars
   int insReq = DatabasePrepare(g_dbHandle,
                                "INSERT INTO candles (symbol, timeframe, time, open, high, low, close, volume) "
                                "VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8);");
   if(insReq == INVALID_HANDLE)
   {
      if(manageTransaction) DatabaseTransactionRollback(g_dbHandle);
      return false;
   }

   for(int i = copied - 1; i >= 0; i--)
   {
      DatabaseReset(insReq);
      if(!DatabaseBind(insReq, 0, symbol) ||
         !DatabaseBind(insReq, 1, tfStr) ||
         !DatabaseBind(insReq, 2, (long)rates[i].time) ||
         !DatabaseBind(insReq, 3, rates[i].open) ||
         !DatabaseBind(insReq, 4, rates[i].high) ||
         !DatabaseBind(insReq, 5, rates[i].low) ||
         !DatabaseBind(insReq, 6, rates[i].close) ||
         !DatabaseBind(insReq, 7, (double)rates[i].tick_volume))
      {
         ok = false;
         break;
      }

      ResetLastError();
      DatabaseRead(insReq);
      int err = GetLastError();
      if(err != 0 && err != ERR_DATABASE_NO_MORE_DATA)
      {
         ok = false;
         break;
      }
   }
   DatabaseFinalize(insReq);

   if(manageTransaction)
   {
      if(ok) DatabaseTransactionCommit(g_dbHandle);
      else   DatabaseTransactionRollback(g_dbHandle);
   }

   return ok;
}

//+------------------------------------------------------------------+
//| Close Database                                                   |
//+------------------------------------------------------------------+
void CloseDatabase()
{
   if(g_dbHandle != INVALID_HANDLE)
   {
      DatabaseClose(g_dbHandle);
      g_dbHandle = INVALID_HANDLE;
      Print("[DB CLOSED] SQLite database closed.");
   }
}
#endif // __DATABASE_MANAGER_MQH__
