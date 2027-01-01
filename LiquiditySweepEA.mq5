//+------------------------------------------------------------------+
//|                                           LiquiditySweepEA.mq5   |
//|          Session-Based Multi-Asset Liquidity Sweep Strategy v2.4 |
//|          Production Demo EA (M1 to M11 Fully Integrated)         |
//|                                  Copyright 2026, Quant Developer |
//+------------------------------------------------------------------+
#property copyright   "Quant Developer"
#property link        ""
#property version     "2.40"
#property description "Session-Based Multi-Asset Liquidity Sweep Strategy v2.4 - Production Demo EA"
#property strict

//--- Core Includes
#include "Include\LiquiditySweep\Defines.mqh"
#include "Include\LiquiditySweep\Inputs.mqh"
#include "Include\LiquiditySweep\SymbolTable.mqh"
#include "Include\LiquiditySweep\TimeManager.mqh"
#include "Include\LiquiditySweep\RiskManager.mqh"
#include "Include\LiquiditySweep\ExecutionLogger.mqh"
#include "Include\LiquiditySweep\StateMachine.mqh"
#include "Include\LiquiditySweep\DatabaseManager.mqh"
#include "Include\LiquiditySweep\ChartVisualizer.mqh"

//--- Global Strategy Subsystems
CSymbolTable          g_symbolTable;
CTimeManager          g_timeManager;
CExecutionLogger      g_execLogger;
CSymbolStateMachine   g_stateMachines[];
bool                  g_symbolActive[];
int                   g_symbolCount = 0;
datetime              g_lastEquityLog = 0;
datetime              g_lastCandleSync = 0;

string PoiKindCode(const ENUM_M4_ZONE_TYPE zType)
{
   switch(zType)
   {
      case M4_ZONE_ORDER_BLOCK: return "OB";
      case M4_ZONE_BREAKER:     return "BRK";
      case M4_ZONE_FVG:         return "FVG";
      case M4_ZONE_BPR:         return "BPR";
      case M4_ZONE_IFVG:        return "IFVG";
      case M4_ZONE_NESTED_FVG:  return "NFVG";
      default:                  return "POI";
   }
}

//+------------------------------------------------------------------+
//| Expert initialization function                                   |
//+------------------------------------------------------------------+
int OnInit()
{
   Print("==================================================================");
   Print("  INITIALIZING SESSION-BASED MULTI-ASSET LIQUIDITY SWEEP EA v2.4 ");
   Print("  DEMO ACCOUNT PRODUCTION ENGINE (M1 - M11 INTEGRATED)           ");
   Print("==================================================================");

   // 1. Mandatory Safety Verification (Account Mode & AllowLiveTrading)
   string safetyMsg = "";
   if(!CRiskManager::VerifyDemoSafety(safetyMsg))
   {
      Alert(safetyMsg);
      return INIT_FAILED;
   }
   long accMode = AccountInfoInteger(ACCOUNT_TRADE_MODE);
   PrintFormat("[SAFETY CONFIRMED] AccountMode=%s | AllowLiveTrading=%s",
               EnumToString((ENUM_ACCOUNT_TRADE_MODE)accMode),
               (AllowLiveTrading ? "true" : "false"));

   // 2. Initialize Symbols Universe (M1) BEFORE opening file/DB handles
   if(!g_symbolTable.Initialize(InpSymbols, InpSymbolAliases))
   {
      PrintFormat("[INIT ERROR] Failed to initialize symbols from '%s'.", InpSymbols);
      return INIT_FAILED;
   }

   g_symbolCount = g_symbolTable.TotalSymbols();
   if(g_symbolCount <= 0 ||
      ArrayResize(g_stateMachines, g_symbolCount) != g_symbolCount ||
      ArrayResize(g_symbolActive, g_symbolCount) != g_symbolCount)
   {
      Print("[INIT ERROR] Failed to allocate state machines for symbol universe.");
      return INIT_FAILED;
   }

   // 3. Initialize Execution Logger (Stage-by-Stage CSV, honoring InpLogToCSV)
   if(InpLogToCSV)
   {
      if(!g_execLogger.Init())
      {
         Print("[INIT WARNING] Could not initialize CSV Execution Logger.");
      }
   }

   // 4. Initialize State Machine for Each Symbol
   int activeSymbols = 0;
   for(int i = 0; i < g_symbolCount; i++)
   {
      g_symbolActive[i] = false;
      SymbolConfig cfg;
      if(g_symbolTable.GetConfigByIndex(i, cfg))
      {
         g_stateMachines[i].Init(cfg.symbol, cfg, &g_timeManager, (InpLogToCSV ? &g_execLogger : NULL));
         if(!cfg.isTradeDisabled)
         {
            g_symbolActive[i] = true;
            activeSymbols++;
            PrintFormat("[ACTIVE SYMBOL] %s (Digits: %d | Point: %.5f | StopBuf: %.1f pts | MaxSpread: %.1f pts)",
                        cfg.symbol, cfg.digits, cfg.pointSize, cfg.stopBufferPoints, cfg.maxSpreadPoints);
         }
         else
         {
            PrintFormat("[TRADE-DISABLED SKIPPED] %s - Trading disabled on broker server.", cfg.symbol);
         }
      }
   }

   if(activeSymbols == 0)
   {
      Print("[INIT ERROR] Zero active tradable symbols in configured universe.");
      g_execLogger.Close();
      return INIT_FAILED;
   }

   // 5. Initialize SQLite Dashboard Bridge & Reconcile Broker History
   if(!InitDatabase("LiquiditySweep.sqlite"))
   {
      Print("[INIT WARNING] Could not initialize SQLite DatabaseManager.");
   }
   else
   {
      SyncBrokerHistoryToDB(InpMagicNumber);
      LogEquitySnapshot(true);
   }

   // 6. Start High-Resolution Millisecond Polling Timer (200 ms)
   int timerMs = (InpTimerIntervalMs > 0 ? InpTimerIntervalMs : 200);
   if(!EventSetMillisecondTimer(timerMs))
   {
      PrintFormat("[TIMER FALLBACK] Failed to set %d ms timer; defaulting to 1-second timer.", timerMs);
      if(!EventSetTimer(1))
      {
         Print("[INIT ERROR] Failed to initialize fallback 1-second timer.");
         g_execLogger.Close();
         CloseDatabase();
         return INIT_FAILED;
      }
   }
   else
   {
      PrintFormat("[TIMER ACTIVE] Multi-symbol polling timer running at %d ms intervals.", timerMs);
   }

   PrintFormat("[M1-M11 READY] Monitoring %d active trading symbols.", activeSymbols);
   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
//| Expert deinitialization function                                 |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   EventKillTimer();
   ClearAllChartVisuals(0);
   g_execLogger.Close();
   CloseDatabase();
   ArrayFree(g_stateMachines);
   ArrayFree(g_symbolActive);
   PrintFormat("[DEINIT] Strategy deinitialized cleanly (Reason: %d).", reason);
}

//+------------------------------------------------------------------+
//| Expert timer function (200 ms polling)                           |
//+------------------------------------------------------------------+
void OnTimer()
{
   datetime currentServerTime = TimeCurrent();
   if(currentServerTime == 0) return;

   // 1. Update each active symbol's state machine
   for(int i = 0; i < g_symbolCount; i++)
   {
      if(!g_symbolActive[i]) continue;
      g_stateMachines[i].Update(currentServerTime);
   }

   // 2. Periodic Dashboard Telemetry Sync (every 1s, single SQLite transaction)
   if(currentServerTime > g_lastEquityLog)
   {
      g_lastEquityLog = currentServerTime;

      bool inTx = BeginDbTransaction();
      LogEquitySnapshot();
      UpdateOpenTradesLivePnL(InpMagicNumber);

      bool chartUpdated = false;
      for(int i = 0; i < g_symbolCount; i++)
      {
         if(!g_symbolActive[i]) continue;
         string sym = g_stateMachines[i].SymbolName();
         if(sym == "") continue;

         AsianRangeData ad = g_stateMachines[i].GetAsianData();
         string stateStr = EnumToString(g_stateMachines[i].GetState());
         string biasStr  = g_stateMachines[i].GetBiasString();
         int zCount      = g_stateMachines[i].GetZonesCount();
         LogSymbolStatus(sym, stateStr, biasStr, ad.high, ad.low, ad.isLocked, zCount);

         // On-Chart Visuals for current chart symbol (honoring InpShowChartPanel)
         if(InpShowChartPanel && sym == _Symbol)
         {
            if(ad.isLocked && ad.isValid && ad.high > ad.low && ad.startTimeServer > 0 && ad.endTimeServer > 0)
            {
               DrawChartAsianRange(0, sym, ad.startTimeServer, ad.endTimeServer, ad.high, ad.low);
               chartUpdated = true;
            }
            ENUM_SYMBOL_STATE curSt = g_stateMachines[i].GetState();
            M4ZoneRecord tz;
            if((curSt == STATE_WAIT_MSS || curSt == STATE_WAIT_ENTRY_FILL || curSt == STATE_MANAGING_TRADE) &&
               g_stateMachines[i].GetTappedZone(tz))
            {
               int boxSpan = (tz.timeframe == "2H" ? 14400 : 7200);
               string kind = PoiKindCode(tz.type);
               string lbl  = StringFormat("%s %s", kind, tz.timeframe);
               DrawChartPOIZone(0, sym, IntegerToString(tz.id), tz.isBullish, tz.barTime, tz.barTime + boxSpan, tz.topPrice, tz.bottomPrice, lbl);
               chartUpdated = true;
            }
            else if(curSt == STATE_WAIT_ZONE_TAP)
            {
               for(int z = 0; z < zCount && z < 2; z++)
               {
                  M4ZoneRecord zr;
                  if(g_stateMachines[i].GetQualZone(z, zr))
                  {
                     int boxSpan = (zr.timeframe == "2H" ? 14400 : 7200);
                     string kind = PoiKindCode(zr.type);
                     string lbl  = StringFormat("%s %s", kind, zr.timeframe);
                     DrawChartPOIZone(0, sym, IntegerToString(zr.id), zr.isBullish, zr.barTime, zr.barTime + boxSpan, zr.topPrice, zr.bottomPrice, lbl);
                     chartUpdated = true;
                  }
               }
            }
         }
      }

      if(inTx) CommitDbTransaction();
      if(chartUpdated) ChartRedraw(0);
   }

   // 3. Periodic Multi-Symbol Multi-TF Candle & Zone Sync (every 5s, single atomic SQLite transaction)
   if(currentServerTime - g_lastCandleSync >= 5)
   {
      g_lastCandleSync = currentServerTime;

      ENUM_TIMEFRAMES tfs[] = { PERIOD_M1, PERIOD_M5, PERIOD_M15, PERIOD_H1, PERIOD_H2 };
      string tfNames[]      = { "1M", "5M", "15M", "1H", "2H" };

      bool inTx = BeginDbTransaction();
      for(int i = 0; i < g_symbolCount; i++)
      {
         if(!g_symbolActive[i]) continue;
         string sym = g_stateMachines[i].SymbolName();
         if(sym == "") continue;

         ClearZonesForSymbol(sym);

         AsianRangeData ad = g_stateMachines[i].GetAsianData();
         if(ad.isLocked && ad.isValid && ad.high > ad.low && ad.startTimeServer > 0 && ad.endTimeServer > 0)
         {
            LogZoneEvent(sym, "ASIAN_RANGE", 0, ad.high, ad.low, ad.startTimeServer, ad.endTimeServer);
         }

         ENUM_SYMBOL_STATE st = g_stateMachines[i].GetState();
         M4ZoneRecord tappedZr;
         if((st == STATE_WAIT_MSS || st == STATE_WAIT_ENTRY_FILL || st == STATE_MANAGING_TRADE) &&
            g_stateMachines[i].GetTappedZone(tappedZr))
         {
            int boxSpan = (tappedZr.timeframe == "2H" ? 14400 : 7200);
            string zTag = StringFormat("HTF_POI_%s_%s", PoiKindCode(tappedZr.type), (tappedZr.timeframe != "" ? tappedZr.timeframe : "1H"));
            LogZoneEvent(sym, zTag, (tappedZr.isBullish ? 1 : -1), tappedZr.topPrice, tappedZr.bottomPrice, tappedZr.barTime, tappedZr.barTime + boxSpan);
         }
         else if(st == STATE_WAIT_ZONE_TAP || st == STATE_BIAS_SET || st == STATE_RANGE_LOCKED)
         {
            int zCount = g_stateMachines[i].GetZonesCount();
            double seenTop[];
            double seenBot[];
            int seenN = 0;
            double dupTol = SymbolInfoDouble(sym, SYMBOL_POINT) * 5.0;
            for(int z = 0; z < zCount && z < 5; z++)
            {
               M4ZoneRecord zr;
               if(g_stateMachines[i].GetQualZone(z, zr))
               {
                  bool dup = false;
                  for(int s = 0; s < seenN; s++)
                  {
                     if(MathAbs(seenTop[s] - zr.topPrice) <= dupTol && MathAbs(seenBot[s] - zr.bottomPrice) <= dupTol)
                     {
                        dup = true;
                        break;
                     }
                  }
                  if(dup) continue;
                  ArrayResize(seenTop, seenN + 1);
                  ArrayResize(seenBot, seenN + 1);
                  seenTop[seenN] = zr.topPrice;
                  seenBot[seenN] = zr.bottomPrice;
                  seenN++;

                  int boxSpan = (zr.timeframe == "2H" ? 14400 : 7200);
                  string zTag = StringFormat("HTF_POI_%s_%s", PoiKindCode(zr.type), (zr.timeframe != "" ? zr.timeframe : "1H"));
                  LogZoneEvent(sym, zTag, (zr.isBullish ? 1 : -1), zr.topPrice, zr.bottomPrice, zr.barTime, zr.barTime + boxSpan);
               }
            }
         }

         // Sync all 5 timeframes (120 bars each so recent trades & POIs remain visible on chart)
         for(int t = 0; t < 5; t++)
         {
            SyncRecentCandlesTF(sym, tfs[t], tfNames[t], 120, false);
         }
      }
      if(inTx) CommitDbTransaction();

      if(InpShowChartPanel)
      {
         CleanupOldChartVisuals(0);
      }
   }
}

//+------------------------------------------------------------------+
//| Expert tick function                                             |
//+------------------------------------------------------------------+
void OnTick()
{
   // Multi-symbol polling is driven uniformly by the 200ms OnTimer() loop.
   // Intentionally decoupled from OnTick() to prevent tick-burst CPU/DB storms.
}
