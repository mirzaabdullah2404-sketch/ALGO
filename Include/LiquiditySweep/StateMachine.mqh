//+------------------------------------------------------------------+
//|                                                 StateMachine.mqh |
//|          Session-Based Multi-Asset Liquidity Sweep Strategy v2.4 |
//|          Integrated M1-M11 State Machine Orchestrator            |
//|                                  Copyright 2026, Quant Developer |
//+------------------------------------------------------------------+
#property copyright "Quant Developer"
#property link      ""
#property strict

#include "Defines.mqh"
#include "Inputs.mqh"
#include "SymbolTable.mqh"
#include "TimeManager.mqh"
#include "AsianRange.mqh"
#include "M3_Trend.mqh"
#include "M4_1_Fibonacci.mqh"
#include "M4_HTF_POI.mqh"
#include "A4a_SignalEngine.mqh"
#include "RiskManager.mqh"
#include "TradeExecution.mqh"
#include "TradeManager.mqh"
#include "DatabaseManager.mqh"
#include "ExecutionLogger.mqh"

//+------------------------------------------------------------------+
//| Per-Symbol State Machine Class                                   |
//+------------------------------------------------------------------+
class CSymbolStateMachine
{
private:
   string               m_symbol;
   SymbolConfig         m_cfg;
   ENUM_SYMBOL_STATE    m_state;
   CTimeManager        *m_timeMgr;
   CExecutionLogger    *m_execLogger;
   CTradeManager        m_tradeMgr;
   CM3TrendAnalyzer     m_m3;

   // Session & Snapshot State
   AsianRangeData       m_asianData;
   ENUM_M3_TREND_BIAS   m_m3Bias;
   string               m_biasStr;
   double               m_eq500;
   M4ZoneRecord         m_qualZones[];
   int                  m_qualZonesCount;

   // Zone Tap & Sweep State
   bool                 m_isTapped;
   M4ZoneRecord         m_tappedZone;
   datetime             m_tapTime;
   double               m_tapPrice;
   double               m_sweepExtreme;

   // MSS & Fib State
   bool                 m_hasMSS;
   string               m_mssTF;
   datetime             m_mssTime;
   double               m_mssPrice;
   datetime             m_dispBarTime;
   double               m_dispClose;
   double               m_dispBody;
   double               m_fib618;
   double               m_fib786;
   double               m_fib700;

   // Pattern & Order State
   bool                 m_hasPattern;
   A4aPatternCandidate  m_chosenPattern;
   double               m_entryPrice;
   double               m_slPrice;
   double               m_lotSize;
   ulong                m_orderTicket;
   ulong                m_posTicket;

   // Telemetry & Trade Report Metadata (read-only cache; zero impact on trade logic)
   datetime             m_fillTime;
   double               m_cachedTP1;
   double               m_cachedTP2;
   bool                 m_tp1HitFlag;
   string               m_setupJson;

   // Overnight / Startup Carryover Position & Pending Cancel Protection (never wiped by ResetSession)
   CTradeManager        m_carryoverMgr;
   ulong                m_carryoverOrderTicket;
   datetime             m_carryoverFillTime;
   double               m_carryoverVol;
   bool                 m_carryoverTP1Hit;
   string               m_carryoverSetupJson;

   // Day tracking
   datetime             m_lastCycleMidnight;
   int                  m_dailyTradesCount;
   string               m_lastStatusMessage;

public:
   CSymbolStateMachine() : m_symbol(""), m_state(STATE_WAIT_ASIAN), m_biasStr("NONE"), m_timeMgr(NULL),
                           m_execLogger(NULL), m_lastCycleMidnight(0), m_dailyTradesCount(0),
                           m_lastStatusMessage("Uninitialized"), m_carryoverOrderTicket(0),
                           m_carryoverFillTime(0), m_carryoverVol(0.0), m_carryoverTP1Hit(false),
                           m_carryoverSetupJson("") {}

   void Init(string symbol, const SymbolConfig &cfg, CTimeManager *timeMgr, CExecutionLogger *logger)
   {
      m_symbol            = symbol;
      m_cfg               = cfg;
      m_timeMgr           = timeMgr;
      m_execLogger        = logger;
      m_state             = STATE_WAIT_ASIAN;
      m_lastCycleMidnight = 0;
      m_dailyTradesCount  = 0;
      m_lastStatusMessage = "Initialized";

      m_tradeMgr.Init(m_symbol, InpMagicNumber);
      m_carryoverMgr.Init(m_symbol, InpMagicNumber);
      m_carryoverOrderTicket = 0;
      m_carryoverFillTime    = 0;
      m_carryoverVol         = 0.0;
      m_carryoverTP1Hit      = false;
      m_carryoverSetupJson   = "";
      m_m3.Init(m_symbol, 200, 30.0, 5, 3);
      ResetSession();
      RecoverOpenPositionOnInit();
   }

   void ResetSession()
   {
      m_state             = STATE_WAIT_ASIAN;
      m_m3Bias            = M3_BIAS_NEUTRAL;
      m_biasStr           = "NONE";
      ZeroMemory(m_asianData);
      m_qualZonesCount    = 0;
      ArrayFree(m_qualZones);
      m_isTapped          = false;
      m_tapTime           = 0;
      m_tapPrice          = 0.0;
      m_sweepExtreme      = 0.0;
      m_hasMSS            = false;
      m_mssTF             = "NONE";
      m_mssTime           = 0;
      m_mssPrice          = 0.0;
      m_dispBarTime       = 0;
      m_dispClose         = 0.0;
      m_dispBody          = 0.0;
      m_fib618            = 0.0;
      m_fib786            = 0.0;
      m_fib700            = 0.0;
      m_hasPattern        = false;
      m_entryPrice        = 0.0;
      m_slPrice           = 0.0;
      m_lotSize           = 0.0;
      m_orderTicket       = 0;
      m_posTicket         = 0;
      m_fillTime          = 0;
      m_cachedTP1         = 0.0;
      m_cachedTP2         = 0.0;
      m_tp1HitFlag        = false;
      m_setupJson         = "";
      m_tradeMgr.DailyReset();
   }

   string             SymbolName() const         { return m_symbol; }
   ENUM_SYMBOL_STATE  GetState() const           { return m_state; }
   int                GetZonesCount() const      { return m_qualZonesCount; }
   bool               IsTapped() const           { return m_isTapped; }
   bool               GetTappedZone(M4ZoneRecord &out) const
   {
      if(!m_isTapped) return false;
      out = m_tappedZone;
      return true;
   }
   int                GetDailyTradesCount() const{ return m_dailyTradesCount; }
   string             GetLastStatus() const      { return m_lastStatusMessage; }
   const AsianRangeData GetAsianData() const     { return m_asianData; }
   string             GetBiasString() const      { return (m_biasStr != NULL && m_biasStr != "") ? m_biasStr : "NONE"; }
   bool               GetQualZone(int idx, M4ZoneRecord &out) const
   {
      if(idx >= 0 && idx < m_qualZonesCount)
      {
         out = m_qualZones[idx];
         return true;
      }
      return false;
   }

   //--- Periodic update invoked on timer (200 ms) and OnTick
   void Update(datetime currentServerTime)
   {
      if(m_symbol == "" || m_cfg.isTradeDisabled || m_cfg.isIndex)
         return;

      // 0. Always manage any overnight carryover open position or pending rollover cancellation
      ProcessCarryover(currentServerTime);

      // 1. Check for Daily Reset (20:00 NY)
      datetime cycleMidnightNY = (m_timeMgr != NULL ? m_timeMgr.GetCurrentTradingCycleNYMidnight(currentServerTime) : 0);
      if(m_lastCycleMidnight != 0 && cycleMidnightNY != m_lastCycleMidnight)
      {
         PerformDailyReset(currentServerTime, cycleMidnightNY);
      }
      m_lastCycleMidnight = cycleMidnightNY;

      // 2. Kill Zone Window: 09:00 to 24:00 Server Time
      datetime kzStartServer = StringToTime(TimeToString(currentServerTime, TIME_DATE) + " 09:00:00");
      datetime kzEndServer   = StringToTime(TimeToString(currentServerTime, TIME_DATE) + " 23:59:59");

      // 3. Process State Machine
      switch(m_state)
      {
         case STATE_WAIT_ASIAN:
            ProcessStateWaitAsian(currentServerTime, kzStartServer);
            break;

         case STATE_RANGE_LOCKED:
            ProcessStateRangeLocked(currentServerTime, kzStartServer);
            break;

         case STATE_WAIT_ZONE_TAP:
            ProcessStateWaitZoneTap(currentServerTime, kzEndServer);
            break;

         case STATE_WAIT_MSS:
            ProcessStateWaitMSS(currentServerTime, kzEndServer);
            break;

         case STATE_WAIT_ENTRY_FILL:
            ProcessStateWaitEntryFill(currentServerTime, kzEndServer);
            break;

         case STATE_MANAGING_TRADE:
            ProcessStateManagingTrade(currentServerTime);
            break;

         case STATE_DONE_FOR_DAY:
            // Awaiting next trading day cycle reset
            break;
      }
   }

private:
   void RecoverOpenPositionOnInit()
   {
      int total = PositionsTotal();
      for(int i = 0; i < total; i++)
      {
         ulong posTicket = PositionGetTicket(i);
         if(posTicket == 0) continue;
         if(PositionGetString(POSITION_SYMBOL) != m_symbol) continue;
         if(PositionGetInteger(POSITION_MAGIC) != (long)InpMagicNumber) continue;

         bool isBull      = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
         double entryPx   = PositionGetDouble(POSITION_PRICE_OPEN);
         double curSL     = PositionGetDouble(POSITION_SL);
         double vol       = PositionGetDouble(POSITION_VOLUME);
         datetime openTm  = (datetime)PositionGetInteger(POSITION_TIME);

         double initialSL = curSL;
         bool partialDone = false;
         bool beDone      = (curSL > 0.0 && MathAbs(curSL - entryPx) <= m_cfg.pointSize * 5.0);

         if(HistorySelectByPosition((long)posTicket))
         {
            int dTotal = HistoryDealsTotal();
            int outCount = 0;
            for(int d = 0; d < dTotal; d++)
            {
               ulong dt = HistoryDealGetTicket(d);
               if(dt == 0) continue;
               long de = HistoryDealGetInteger(dt, DEAL_ENTRY);
               if(de == DEAL_ENTRY_IN)
               {
                  ulong ord = (ulong)HistoryDealGetInteger(dt, DEAL_ORDER);
                  if(ord > 0 && HistoryOrderSelect(ord))
                  {
                     double origSL = HistoryOrderGetDouble(ord, ORDER_SL);
                     if(origSL > 0.0) initialSL = origSL;
                  }
               }
               else if(de == DEAL_ENTRY_OUT || de == DEAL_ENTRY_INOUT)
               {
                  outCount++;
               }
            }
            if(outCount > 0) partialDone = true;
         }

         if(initialSL <= 0.0) initialSL = curSL;
         double riskDist = MathAbs(entryPx - initialSL);
         if(riskDist <= 0.0) continue;

         int digits = (m_cfg.digits > 0 ? m_cfg.digits : 5);
         double tp1 = NormalizeDouble((isBull ? entryPx + InpTP1_RR * riskDist : entryPx - InpTP1_RR * riskDist), digits);
         double tp2 = NormalizeDouble((isBull ? entryPx + InpTP2_RR * riskDist : entryPx - InpTP2_RR * riskDist), digits);

         m_carryoverMgr.AttachExistingPosition(posTicket, isBull, entryPx, initialSL, tp1, tp2, partialDone, beDone);
         m_carryoverFillTime  = openTm;
         m_carryoverVol       = vol;
         m_carryoverTP1Hit    = partialDone;
         m_carryoverSetupJson = "";

         PrintFormat("[CARRYOVER RECOVERED] %s Pos #%I64u | Entry: %.*f | SL: %.*f | TP1: %.*f | TP2: %.*f",
                     m_symbol, posTicket, digits, entryPx, digits, curSL, digits, tp1, digits, tp2);
         break;
      }
   }

   void ProcessCarryover(datetime currentServerTime)
   {
      // 1. Retry cancelling any stale rollover order that hit [Market closed] at 24:00
      if(m_carryoverOrderTicket > 0)
      {
         string err = "";
         if(CTradeExecution::CancelPendingOrder(m_carryoverOrderTicket, "Post-rollover cleanup of expired limit order", err) ||
            !OrderSelect(m_carryoverOrderTicket))
         {
            m_carryoverOrderTicket = 0;
         }
      }

      // 2. Manage carryover overnight / recovered open position until TP1/TP2/SL close
      ulong carryPos = m_carryoverMgr.GetPosTicket();
      if(carryPos == 0) return;

      bool isBull   = m_carryoverMgr.IsBullish();
      double entry  = m_carryoverMgr.GetEntryPrice();
      double initSL = m_carryoverMgr.GetInitialSL();
      double tp1    = m_carryoverMgr.GetTP1Price();
      double tp2    = m_carryoverMgr.GetTP2Price();
      int dirVal    = (isBull ? 0 : 1);

      string actionDesc = "";
      bool stillActive = m_carryoverMgr.ManagePosition(actionDesc);
      if(!stillActive)
      {
         double realizedPnl = 0.0;
         double exitPrice   = 0.0;
         datetime exitTime  = currentServerTime;
         if(HistorySelectByPosition((long)carryPos))
         {
            int deals = HistoryDealsTotal();
            for(int d = 0; d < deals; d++)
            {
               ulong dTicket = HistoryDealGetTicket(d);
               if(dTicket > 0)
               {
                  realizedPnl += HistoryDealGetDouble(dTicket, DEAL_PROFIT) +
                                 HistoryDealGetDouble(dTicket, DEAL_SWAP) +
                                 HistoryDealGetDouble(dTicket, DEAL_COMMISSION);
                  long dEntry = HistoryDealGetInteger(dTicket, DEAL_ENTRY);
                  if(dEntry == DEAL_ENTRY_OUT || dEntry == DEAL_ENTRY_INOUT)
                  {
                     double p = HistoryDealGetDouble(dTicket, DEAL_PRICE);
                     datetime dt = (datetime)HistoryDealGetInteger(dTicket, DEAL_TIME);
                     if(p > 0.0) exitPrice = p;
                     if(dt > 0)  exitTime  = dt;
                  }
               }
            }
         }
         int tp1Hit = (m_carryoverTP1Hit || StringFind(actionDesc, "TP1") >= 0) ? 1 : 0;
         int tp2Hit = (StringFind(actionDesc, "Hit TP2") >= 0) ? 1 : 0;
         int slHit  = (StringFind(actionDesc, "stopped out") >= 0 || realizedPnl < 0.0) ? 1 : 0;
         string closeReason = (tp2Hit == 1 ? "TP2" : (tp1Hit == 1 && slHit == 0 ? "TP1" : (slHit == 1 ? "SL" : "CLOSED")));
         if(exitPrice <= 0.0)
         {
            if(tp2Hit == 1 && tp2 > 0.0) exitPrice = tp2;
            else if(tp1Hit == 1 && tp1 > 0.0) exitPrice = tp1;
         }

         LogTradeEvent(carryPos, m_symbol, dirVal, entry, initSL, tp1, tp2,
                       m_carryoverVol, realizedPnl, "CLOSED",
                       m_carryoverFillTime, exitPrice, exitTime, closeReason, tp1Hit, tp2Hit, slHit, m_carryoverSetupJson);

         if(m_execLogger != NULL)
         {
            ExecutionStageRecord logRec;
            ZeroMemory(logRec);
            logRec.timestamp  = currentServerTime;
            logRec.symbol     = m_symbol;
            logRec.dateStr    = TimeToString(currentServerTime, TIME_DATE);
            logRec.stage      = "POSITION_CLOSED";
            logRec.posTicket  = carryPos;
            logRec.closeTime  = exitTime;
            logRec.closePrice = exitPrice;
            logRec.pnl        = realizedPnl;
            logRec.note       = actionDesc;
            m_execLogger.LogStage(logRec);
         }
         m_carryoverTP1Hit = false;
         m_carryoverSetupJson = "";
      }
      else if(StringFind(actionDesc, "Hit TP1") >= 0)
      {
         m_carryoverTP1Hit = true;
         LogTradeEvent(carryPos, m_symbol, dirVal, entry, entry, tp1, tp2,
                       m_carryoverVol, 0.0, "OPEN",
                       m_carryoverFillTime, 0.0, 0, "TP1_HIT_BE", 1, 0, 0, m_carryoverSetupJson);
      }
   }

   void PerformDailyReset(datetime currentServerTime, datetime newCycleMidnight)
   {
      // Hand off any live overnight position into m_carryoverMgr before clearing daily session state
      ulong livePos = m_tradeMgr.GetPosTicket();
      if(livePos > 0 && PositionSelectByTicket(livePos))
      {
         m_carryoverMgr.AttachExistingPosition(livePos, m_tradeMgr.IsBullish(), m_entryPrice, m_slPrice,
                                               m_cachedTP1, m_cachedTP2,
                                               m_tradeMgr.IsPartialClosed(), m_tradeMgr.IsBreakevenSet());
         m_carryoverFillTime  = m_fillTime;
         m_carryoverVol       = m_lotSize;
         m_carryoverTP1Hit    = m_tp1HitFlag;
         m_carryoverSetupJson = m_setupJson;
         PrintFormat("[CARRYOVER] %s Preserved live Pos #%I64u across daily reset", m_symbol, livePos);
      }

      // Cancel or hand off any unfilled pending order so rollover Market Closed never orphans it
      if(m_orderTicket > 0 && OrderSelect(m_orderTicket))
      {
         string err = "";
         if(!CTradeExecution::CancelPendingOrder(m_orderTicket, "Daily Reset Pending Order Cleanup", err) && OrderSelect(m_orderTicket))
         {
            m_carryoverOrderTicket = m_orderTicket;
         }
      }

      ResetSession();
      m_dailyTradesCount  = 0;
      m_lastStatusMessage = "Daily Reset (New Day)";
      PrintFormat("[DAILY RESET] %s Reset complete for server time %s", m_symbol, TimeToString(currentServerTime, TIME_DATE|TIME_MINUTES));
   }

   //--- State 0: WAIT_ASIAN (Until 07:00 Server Time)
   void ProcessStateWaitAsian(datetime currentServerTime, datetime kzStartServer)
   {
      datetime asianEndServer = StringToTime(TimeToString(currentServerTime, TIME_DATE) + " 07:00:00");
      if(currentServerTime < asianEndServer)
      {
         m_lastStatusMessage = "Forming Asian Range (Ends 07:00)";
         return;
      }

      // Asian Range Lock: 16 closed 15M bars before 07:00 (03:00 to 07:00)
      MqlRates rates15M[];
      int n15M = SafeCopyClosedRates(m_symbol, PERIOD_M15, asianEndServer, 16, rates15M);
      if(n15M < 12)
      {
         m_lastStatusMessage = "Insufficient Asian 15M bars";
         return;
      }

      m_asianData.high = -DBL_MAX;
      m_asianData.low  =  DBL_MAX;
      for(int i = 0; i < n15M; i++)
      {
         if(rates15M[i].high > m_asianData.high) m_asianData.high = rates15M[i].high;
         if(rates15M[i].low  < m_asianData.low)  m_asianData.low  = rates15M[i].low;
      }
      m_asianData.startTimeServer = rates15M[0].time;
      m_asianData.endTimeServer   = asianEndServer;
      m_asianData.rangePoints     = (m_asianData.high - m_asianData.low) / m_cfg.pointSize;
      m_asianData.isLocked        = true;
      m_asianData.isValid         = true;

      // Log Asian Range
      if(m_execLogger != NULL)
      {
         ExecutionStageRecord logRec;
         ZeroMemory(logRec);
         logRec.timestamp = currentServerTime;
         logRec.symbol    = m_symbol;
         logRec.dateStr   = TimeToString(currentServerTime, TIME_DATE);
         logRec.stage     = "ASIAN_RANGE";
         logRec.asianHigh = m_asianData.high;
         logRec.asianLow  = m_asianData.low;
         logRec.note      = StringFormat("Asian Range locked: %.1f pts", m_asianData.rangePoints);
         m_execLogger.LogStage(logRec);
      }

      m_state = STATE_RANGE_LOCKED;
      m_lastStatusMessage = StringFormat("Asian Locked (%.5f - %.5f)", m_asianData.high, m_asianData.low);
   }

   //--- State 1: RANGE_LOCKED -> Await 09:00 Snapshot
   void ProcessStateRangeLocked(datetime currentServerTime, datetime kzStartServer)
   {
      if(currentServerTime < kzStartServer)
      {
         m_lastStatusMessage = "Awaiting 09:00 Kill Zone Snapshot";
         return;
      }

      // 1. M3 Waterfall Bias at 09:00
      M3WaterfallResult m3Res;
      m_m3.EvaluateWaterfall(kzStartServer, m3Res);
      ENUM_M3_TREND_BIAS rawBias = m3Res.overallBias;
      bool isBull = (rawBias == M3_BIAS_BULLISH || rawBias == M3_BIAS_STRONG_BULLISH);
      bool isBear = (rawBias == M3_BIAS_BEARISH || rawBias == M3_BIAS_STRONG_BEARISH);
      m_biasStr = (isBull ? "BULLISH" : (isBear ? "BEARISH" : "UNCLEAR"));

      if(!isBull && !isBear)
      {
         m_state = STATE_DONE_FOR_DAY;
         m_lastStatusMessage = "Skipped: M3 Bias Unclear";
         LogSkip(currentServerTime, "M3 Bias Unclear", "No clear structure break on 2H/1H");
         return;
      }

      m_m3Bias = (isBull ? M3_BIAS_BULLISH : M3_BIAS_BEARISH);

      // 2. Module 4.1 Fibonacci Leg & Equilibrium
      ENUM_TIMEFRAMES activeTF = (m3Res.activeTimeframe == "2H" ? PERIOD_H2 : PERIOD_H1);
      M3TimeframeResult activeM3Res = (m3Res.activeTimeframe == "2H" ? m3Res.h2 : m3Res.h1);

      MqlRates ratesTF[];
      int nTF = SafeCopyClosedRates(m_symbol, activeTF, kzStartServer, 200, ratesTF);

      M41FibLevels fib;
      bool activeIsBull = (activeM3Res.bias == M3_BIAS_BULLISH || activeM3Res.bias == M3_BIAS_STRONG_BULLISH);
      double dynLvl  = (activeIsBull ? activeM3Res.dynamicHigh : activeM3Res.dynamicLow);
      double protLvl = (activeIsBull ? activeM3Res.protectedLow : activeM3Res.protectedHigh);
      ENUM_M3_TREND_BIAS legBias = (activeIsBull ? M3_BIAS_BULLISH : M3_BIAS_BEARISH);
      CM41FibonacciEngine::CalculateFib(ratesTF, nTF, legBias, activeM3Res.latestEvent,
                                        dynLvl, protLvl, m3Res.activeTimeframe, fib);
      m_eq500 = fib.eq500;

      // 3. Map Qualifying Zones at 09:00 Snapshot (Closest POIs outside Asian Range)
      CM4HTFPOIEngine::MapQualifyingZones(m_symbol, kzStartServer, m_m3Bias, m_eq500,
                                          m_asianData.high, m_asianData.low, m_qualZones, 200, InpMaxActivePOIs);
      m_qualZonesCount = ArraySize(m_qualZones);

      if(m_qualZonesCount == 0)
      {
         m_state = STATE_DONE_FOR_DAY;
         m_lastStatusMessage = "Skipped: 0 Qualifying Zones at 09:00";
         LogSkip(currentServerTime, "No Qualifying Zones", "No unmitigated POIs beyond Asian extreme in EQ");
         return;
      }

      // Log Snapshot
      if(m_execLogger != NULL)
      {
         ExecutionStageRecord logRec;
         ZeroMemory(logRec);
         logRec.timestamp      = currentServerTime;
         logRec.symbol         = m_symbol;
         logRec.dateStr        = TimeToString(currentServerTime, TIME_DATE);
         logRec.stage          = "BIAS_SNAPSHOT";
         logRec.asianHigh      = m_asianData.high;
         logRec.asianLow       = m_asianData.low;
         logRec.bias           = m_biasStr;
         logRec.qualZonesCount = m_qualZonesCount;
         logRec.note           = StringFormat("Snapshot: %d qualifying zones mapped (EQ: %.5f)", m_qualZonesCount, m_eq500);
         m_execLogger.LogStage(logRec);
      }

      m_state = STATE_WAIT_ZONE_TAP;
      m_lastStatusMessage = StringFormat("Monitoring Tap (%d Zones | %s)", m_qualZonesCount, m_biasStr);
   }

   //--- State 2: WAIT_ZONE_TAP -> Tick-level tap detection with 200 ms timer
   void ProcessStateWaitZoneTap(datetime currentServerTime, datetime kzEndServer)
   {
      if(currentServerTime >= kzEndServer)
      {
         m_state = STATE_DONE_FOR_DAY;
         m_lastStatusMessage = "Skipped: No Tap Before 24:00";
         LogSkip(currentServerTime, "No Tap Before 24:00", "Price did not tap qualifying POI during Kill Zone");
         return;
      }

      double bid = SymbolInfoDouble(m_symbol, SYMBOL_BID);
      double ask = SymbolInfoDouble(m_symbol, SYMBOL_ASK);
      bool isBull = (m_m3Bias == M3_BIAS_BULLISH);

      int tappedIdx = -1;
      for(int z = 0; z < m_qualZonesCount; z++)
      {
         if(isBull)
         {
            // Bullish: Bid dips into discount zone top
            if(bid <= m_qualZones[z].topPrice)
            {
               tappedIdx = z;
               break;
            }
         }
         else
         {
            // Bearish: Ask rises into premium zone bottom
            if(ask >= m_qualZones[z].bottomPrice)
            {
               tappedIdx = z;
               break;
            }
         }
      }

      if(tappedIdx >= 0)
      {
         m_isTapped     = true;
         m_tappedZone   = m_qualZones[tappedIdx];
         m_tapTime      = currentServerTime;
         m_tapPrice     = (isBull ? bid : ask);
         m_sweepExtreme = m_tapPrice;

         if(m_execLogger != NULL)
         {
            ExecutionStageRecord logRec;
            ZeroMemory(logRec);
            logRec.timestamp      = currentServerTime;
            logRec.symbol         = m_symbol;
            logRec.dateStr        = TimeToString(currentServerTime, TIME_DATE);
            logRec.stage          = "ZONE_TAP";
            logRec.asianHigh      = m_asianData.high;
            logRec.asianLow       = m_asianData.low;
            logRec.bias           = m_biasStr;
            logRec.qualZonesCount = m_qualZonesCount;
            logRec.tapTime        = m_tapTime;
            logRec.tapPrice       = m_tapPrice;
            logRec.sweepExtreme   = m_sweepExtreme;
            logRec.note           = StringFormat("Tapped %s (%s) @ %.5f",
                                                 CM4HTFPOIEngine::ZoneTypeToString(m_tappedZone.type),
                                                 m_tappedZone.timeframe, m_tapPrice);
            m_execLogger.LogStage(logRec);
         }

         m_state = STATE_WAIT_MSS;
         m_lastStatusMessage = StringFormat("Tapped %s! Watching 5M/1M MSS",
                                            CM4HTFPOIEngine::ZoneTypeToString(m_tappedZone.type));
      }
   }

   //--- State 3: WAIT_MSS -> Watch 5M and 1M for MSS displacement
   void ProcessStateWaitMSS(datetime currentServerTime, datetime kzEndServer)
   {
      if(currentServerTime >= kzEndServer)
      {
         m_state = STATE_DONE_FOR_DAY;
         m_lastStatusMessage = "Skipped: Tap Without MSS";
         LogSkip(currentServerTime, "Tap Without MSS", "Price tapped HTF POI but no MSS displacement confirmed before 24:00");
         return;
      }

      double bid = SymbolInfoDouble(m_symbol, SYMBOL_BID);
      double ask = SymbolInfoDouble(m_symbol, SYMBOL_ASK);
      bool isBull = (m_m3Bias == M3_BIAS_BULLISH);

      // 1. Update sweep extreme
      if(isBull)  m_sweepExtreme = MathMin(m_sweepExtreme, bid);
      else        m_sweepExtreme = MathMax(m_sweepExtreme, ask);

      // 2. Check if zone far boundary breached
      if((isBull && bid < m_tappedZone.bottomPrice) || (!isBull && ask > m_tappedZone.topPrice))
      {
         m_state = STATE_DONE_FOR_DAY;
         m_lastStatusMessage = "Cancelled: Tapped Zone Far Boundary Breached";
         LogSkip(currentServerTime, "Zone Far Boundary Breached", "Price blew through tapped POI completely");
         return;
      }

      // 3. Check 5M (primary) and 1M for closed candle MSS with displacement
      ENUM_TIMEFRAMES checkTFs[2] = {PERIOD_M5, PERIOD_M1};
      string tfLabels[2] = {"5M", "1M"};

      for(int t = 0; t < 2; t++)
      {
         MqlRates ltfRates[];
         ArraySetAsSeries(ltfRates, false);
         int nLTF = CopyRates(m_symbol, checkTFs[t], m_tapTime - 3600*4, currentServerTime, ltfRates);
         if(nLTF < 20) continue;

         int lastBar = nLTF - 1;
         if(ltfRates[lastBar].time < m_tapTime) continue;

         A4aLTFSwing swings[];
         CA4aSignalEngine::Extract2CandleSwings(ltfRates, nLTF - 1, swings);
         int sCount = ArraySize(swings);
         if(sCount == 0) continue;

         int oppSwingIdx = -1;
         string targetType = (isBull ? "HIGH" : "LOW");
         for(int s = sCount - 1; s >= 0; s--)
         {
            if(swings[s].type == targetType && swings[s].time >= m_tapTime - 3600*2 && swings[s].idx < lastBar)
            {
               oppSwingIdx = s;
               break;
            }
         }
         if(oppSwingIdx < 0) continue;

         double oppPrice = swings[oppSwingIdx].price;
         bool broke = (isBull ? (ltfRates[lastBar].close > oppPrice) : (ltfRates[lastBar].close < oppPrice));

         if(broke)
         {
            double body = MathAbs(ltfRates[lastBar].close - ltfRates[lastBar].open);
            double rng  = ltfRates[lastBar].high - ltfRates[lastBar].low;
            double avgB = CA4aSignalEngine::GetAvgBodySize(ltfRates, lastBar - 1, InpDisplacementLookback);

            bool passDispBody  = (avgB > 0.0 && body >= (InpDisplacementMultiplier * avgB));
            bool passDispRatio = (rng > 0.0 && body >= (InpDisplacementBodyRatio * rng));

            if(!InpRequireMSSDisplacement || (passDispBody && passDispRatio))
            {
               // MSS Confirmed!
               m_hasMSS      = true;
               m_mssTF       = tfLabels[t];
               m_mssTime     = ltfRates[lastBar].time;
               m_mssPrice    = ltfRates[lastBar].close;
               m_dispBarTime = ltfRates[lastBar].time;
               m_dispClose   = ltfRates[lastBar].close;
               m_dispBody    = body;

               // Log separate stage MSS_CONFIRMED
               if(m_execLogger != NULL)
               {
                  ExecutionStageRecord logRec;
                  ZeroMemory(logRec);
                  logRec.timestamp    = currentServerTime;
                  logRec.symbol       = m_symbol;
                  logRec.dateStr      = TimeToString(currentServerTime, TIME_DATE);
                  logRec.stage        = "MSS_CONFIRMED";
                  logRec.asianHigh    = m_asianData.high;
                  logRec.asianLow     = m_asianData.low;
                  logRec.bias         = m_biasStr;
                  logRec.mssTime      = m_mssTime;
                  logRec.mssTF        = m_mssTF;
                  logRec.mssPrice     = m_mssPrice;
                  logRec.dispBody     = m_dispBody;
                  logRec.sweepExtreme = m_sweepExtreme;
                  logRec.note         = StringFormat("MSS confirmed on %s (Body: %.5f)", m_mssTF, m_dispBody);
                  m_execLogger.LogStage(logRec);
               }

               // Step 3: Draw LTF Fibonacci
               double legRng = MathAbs(m_dispClose - m_sweepExtreme);
               if(legRng <= 0.0) continue;

               if(isBull)
               {
                  m_fib618 = m_dispClose - 0.618 * legRng;
                  m_fib786 = m_dispClose - 0.786 * legRng;
                  m_fib700 = m_dispClose - 0.700 * legRng;
               }
               else
               {
                  m_fib618 = m_dispClose + 0.618 * legRng;
                  m_fib786 = m_dispClose + 0.786 * legRng;
                  m_fib700 = m_dispClose + 0.700 * legRng;
               }

               // Step 4: Scan Entry Patterns in Pocket
               if(!ScanEntryPatternInPocket(checkTFs[t], m_fib618, m_fib786, m_fib700))
               {
                  m_state = STATE_DONE_FOR_DAY;
                  m_lastStatusMessage = "Skipped: No Pattern in Pocket";
                  LogSkip(currentServerTime, "No Pattern in Pocket", "MSS confirmed but zero qualifying patterns in pocket");
                  return;
               }

               // Log separate stage PATTERN_SELECTED
               if(m_execLogger != NULL)
               {
                  ExecutionStageRecord logRec;
                  ZeroMemory(logRec);
                  logRec.timestamp    = currentServerTime;
                  logRec.symbol       = m_symbol;
                  logRec.dateStr      = TimeToString(currentServerTime, TIME_DATE);
                  logRec.stage        = "PATTERN_SELECTED";
                  logRec.asianHigh    = m_asianData.high;
                  logRec.asianLow     = m_asianData.low;
                  logRec.bias         = m_biasStr;
                  logRec.mssTime      = m_mssTime;
                  logRec.mssTF        = m_mssTF;
                  logRec.fib618       = m_fib618;
                  logRec.fib786       = m_fib786;
                  logRec.fib700       = m_fib700;
                  logRec.patternType  = m_chosenPattern.type;
                  logRec.patternTF    = m_chosenPattern.tf;
                  logRec.entryPrice   = m_chosenPattern.entryPrice;
                  logRec.note         = StringFormat("Pattern selected: %s (%s) @ %.5f", m_chosenPattern.type, m_chosenPattern.tf, m_chosenPattern.entryPrice);
                  m_execLogger.LogStage(logRec);
               }

               // Step 5 & 6: Order Sizing & Placement
               ExecuteOrderPlacement(currentServerTime);
               return;
            }
         }
      }
   }

   //--- Scan Entry Pattern in pocket in priority order (OB -> FVG -> Nested FVG -> Breaker -> iFVG)
   bool ScanEntryPatternInPocket(ENUM_TIMEFRAMES mssTFEnum, double fib618, double fib786, double fib700)
   {
      double pTop = MathMax(fib618, fib786);
      double pBot = MathMin(fib618, fib786);
      bool isBull = (m_m3Bias == M3_BIAS_BULLISH);

      MqlRates moveRates[];
      ArraySetAsSeries(moveRates, false);
      int nMove = CopyRates(m_symbol, mssTFEnum, m_tapTime - 3600, m_dispBarTime + 300, moveRates);
      if(nMove < 5) return false;

      A4aPatternCandidate candidates[];
      int candCount = 0;
      ArrayResize(candidates, 50);

      double minFvgSize = (StringFind(m_symbol, "JPY") >= 0 ? 0.04 : (StringFind(m_symbol, "XAU") >= 0 ? 0.40 : 0.0003));

      // 1. Order Block
      for(int i = nMove - 2; i >= 1; i--)
      {
         bool isOpp = (isBull ? (moveRates[i].close < moveRates[i].open) : (moveRates[i].close > moveRates[i].open));
         if(isOpp)
         {
            double obTop = moveRates[i].high;
            double obBot = moveRates[i].low;
            if(candCount < 50 && ((isBull && obTop >= pBot && obBot <= pTop) || (!isBull && obBot <= pTop && obTop >= pBot)))
            {
               candidates[candCount].type          = "ORDER_BLOCK";
               candidates[candCount].tf            = m_mssTF;
               candidates[candCount].barTime       = moveRates[i].time;
               candidates[candCount].topPrice      = obTop;
               candidates[candCount].bottomPrice   = obBot;
               candidates[candCount].entryPrice    = (isBull ? obTop : obBot);
               candidates[candCount].distToMidline = MathAbs(((obTop + obBot) / 2.0) - fib700);
               candidates[candCount].priority      = 1;
               candCount++;
               break;
            }
         }
      }

      // 2. FVG
      for(int i = 2; i < nMove; i++)
      {
         bool isFvgBull = (moveRates[i].low > moveRates[i-2].high);
         bool isFvgBear = (moveRates[i].high < moveRates[i-2].low);
         if((isBull && isFvgBull) || (!isBull && isFvgBear))
         {
            double fTop = (isBull ? moveRates[i].low : moveRates[i-2].low);
            double fBot = (isBull ? moveRates[i-2].high : moveRates[i].high);
            if(fTop > fBot && (fTop - fBot) >= minFvgSize)
            {
               if(candCount < 50 && ((isBull && fTop >= pBot && fBot <= pTop) || (!isBull && fBot <= pTop && fTop >= pBot)))
               {
                  candidates[candCount].type          = "FVG";
                  candidates[candCount].tf            = m_mssTF;
                  candidates[candCount].barTime       = moveRates[i].time;
                  candidates[candCount].topPrice      = fTop;
                  candidates[candCount].bottomPrice   = fBot;
                  candidates[candCount].entryPrice    = (isBull ? fTop : fBot);
                  candidates[candCount].distToMidline = MathAbs(((fTop + fBot) / 2.0) - fib700);
                  candidates[candCount].priority      = 2;
                  candCount++;
               }
            }
         }
      }

      // 3. Breaker Block
      for(int i = 1; i < nMove - 1; i++)
      {
         bool wasOpp = (isBull ? (moveRates[i].close > moveRates[i].open) : (moveRates[i].close < moveRates[i].open));
         if(wasOpp)
         {
            double bTop = moveRates[i].high;
            double bBot = moveRates[i].low;
            bool broken = false;
            for(int k = i + 1; k < nMove; k++)
            {
               if(isBull && moveRates[k].close > bTop) { broken = true; break; }
               if(!isBull && moveRates[k].close < bBot) { broken = true; break; }
            }
            if(candCount < 50 && broken && ((isBull && bTop >= pBot && bBot <= pTop) || (!isBull && bBot <= pTop && bTop >= pBot)))
            {
               candidates[candCount].type          = "BREAKER";
               candidates[candCount].tf            = m_mssTF;
               candidates[candCount].barTime       = moveRates[i].time;
               candidates[candCount].topPrice      = bTop;
               candidates[candCount].bottomPrice   = bBot;
               candidates[candCount].entryPrice    = (isBull ? bTop : bBot);
               candidates[candCount].distToMidline = MathAbs(((bTop + bBot) / 2.0) - fib700);
               candidates[candCount].priority      = 4;
               candCount++;
            }
         }
      }

      // 4. iFVG
      for(int i = 2; i < nMove - 1; i++)
      {
         bool isFvgBull = (moveRates[i].low > moveRates[i-2].high);
         bool isFvgBear = (moveRates[i].high < moveRates[i-2].low);
         if((isBull && isFvgBear) || (!isBull && isFvgBull))
         {
            double ifTop = (isFvgBear ? moveRates[i-2].low : moveRates[i].low);
            double ifBot = (isFvgBear ? moveRates[i].high : moveRates[i-2].high);
            if(ifTop > ifBot)
            {
               bool broken = false;
               for(int k = i + 1; k < nMove; k++)
               {
                  if(isBull && moveRates[k].close > ifTop) { broken = true; break; }
                  if(!isBull && moveRates[k].close < ifBot) { broken = true; break; }
               }
               if(candCount < 50 && broken && ((isBull && ifTop >= pBot && ifBot <= pTop) || (!isBull && ifBot <= pTop && ifTop >= pBot)))
               {
                  candidates[candCount].type          = "IFVG";
                  candidates[candCount].tf            = m_mssTF;
                  candidates[candCount].barTime       = moveRates[i].time;
                  candidates[candCount].topPrice      = ifTop;
                  candidates[candCount].bottomPrice   = ifBot;
                  candidates[candCount].entryPrice    = (isBull ? ifTop : ifBot);
                  candidates[candCount].distToMidline = MathAbs(((ifTop + ifBot) / 2.0) - fib700);
                  candidates[candCount].priority      = 5;
                  candCount++;
               }
            }
         }
      }

      if(candCount == 0) return false;

      // Select highest priority, nearest 70% midline
      int bestPriority = 999;
      for(int c = 0; c < candCount; c++)
         if(candidates[c].priority < bestPriority) bestPriority = candidates[c].priority;

      int chosen = -1;
      double minDist = 999999.0;
      for(int c = 0; c < candCount; c++)
      {
         if(candidates[c].priority == bestPriority && candidates[c].distToMidline < minDist)
         {
            minDist = candidates[c].distToMidline;
            chosen = c;
         }
      }

      if(chosen >= 0)
      {
         m_hasPattern    = true;
         m_chosenPattern = candidates[chosen];
         return true;
      }

      return false;
   }

   //--- Execute Limit Order Placement with Safety Checks & Lot Sizing
   void ExecuteOrderPlacement(datetime currentServerTime)
   {
      bool isBull = (m_m3Bias == M3_BIAS_BULLISH);
      double stopBuffer = m_cfg.stopBufferPoints * m_cfg.pointSize;

      // Step 5: Near edge entry, far edge + buffer stop
      m_entryPrice = m_chosenPattern.entryPrice;
      m_slPrice    = (isBull ? (m_chosenPattern.bottomPrice - stopBuffer) : (m_chosenPattern.topPrice + stopBuffer));

      // Safety Checks (M11 & Mandatory Rules)
      string safetyErr = "";
      if(!CRiskManager::VerifyDemoSafety(safetyErr))
      {
         m_state = STATE_DONE_FOR_DAY;
         m_lastStatusMessage = "Blocked: Safety Lock";
         LogSkip(currentServerTime, "Safety Lock", safetyErr);
         return;
      }

      // 1. Stopped out today rule: "no re-entry after a stop-out"
      if(m_tradeMgr.IsStoppedOutToday())
      {
         m_state = STATE_DONE_FOR_DAY;
         m_lastStatusMessage = "Skipped: Stopped Out Today";
         LogSkip(currentServerTime, "Stopped Out Today", "Rule: No re-entry allowed after stop-out");
         return;
      }

      // 2. Daily trades limit: "at most 4 trades per day in total"
      int totalDailyTrades = CRiskManager::GetDailyTradesTotal(InpMagicNumber);
      if(totalDailyTrades >= InpMaxDailyTradesTotal)
      {
         m_state = STATE_DONE_FOR_DAY;
         m_lastStatusMessage = "Skipped: Daily Trades Cap (4) Reached";
         LogSkip(currentServerTime, "Daily Trades Cap", "Total trades today reached 4");
         return;
      }

      // 3. One trade per symbol per day
      if(m_dailyTradesCount >= 1)
      {
         m_state = STATE_DONE_FOR_DAY;
         m_lastStatusMessage = "Skipped: Symbol Daily Limit (1) Reached";
         LogSkip(currentServerTime, "Symbol Daily Limit", "One trade per symbol limit reached");
         return;
      }

      // 4. Daily Kill Switch: "stop opening trades if day's loss reaches 3%"
      string killReason = "";
      if(!CRiskManager::CheckDailyKillSwitch(InpMagicNumber, 3.0, killReason))
      {
         m_state = STATE_DONE_FOR_DAY;
         m_lastStatusMessage = "Skipped: Daily Kill Switch (3% Loss)";
         LogSkip(currentServerTime, "Daily Kill Switch", killReason);
         return;
      }

      // 5. Currency exposure cap: "2-per-currency exposure cap"
      int expBase  = CRiskManager::GetCurrencyExposureCount(m_cfg.baseCurrency, InpMagicNumber);
      int expQuote = CRiskManager::GetCurrencyExposureCount(m_cfg.quoteCurrency, InpMagicNumber);
      if(expBase >= InpMaxCurrencyExposure || expQuote >= InpMaxCurrencyExposure)
      {
         m_state = STATE_DONE_FOR_DAY;
         m_lastStatusMessage = "Skipped: Currency Exposure Cap (2) Hit";
         LogSkip(currentServerTime, "Currency Exposure Cap", "At most 2 trades per currency allowed");
         return;
      }

      // 6. Total open risk cap: "3% total open risk stays"
      double openRisk = CRiskManager::GetTotalOpenRiskPercent(InpMagicNumber);
      if(openRisk + InpRiskPercent > InpMaxTotalOpenRisk)
      {
         m_state = STATE_DONE_FOR_DAY;
         m_lastStatusMessage = "Skipped: Open Risk Cap (3%) Exceeded";
         LogSkip(currentServerTime, "Open Risk Cap", StringFormat("Total open risk would exceed 3%% (Current: %.1f%%)", openRisk));
         return;
      }

      // 7. Calculate 1% Lot Size & Spread/Stop checks
      string lotSkipReason = "";
      double intendedRisk = 0.0;
      double actualRisk = 0.0;
      if(!CRiskManager::CalculateLotSize(m_symbol, m_entryPrice, m_slPrice, m_cfg,
                                         InpRiskPercent, m_lotSize, intendedRisk, actualRisk, lotSkipReason))
      {
         m_state = STATE_DONE_FOR_DAY;
         m_lastStatusMessage = StringFormat("Skipped: %s", lotSkipReason);
         LogSkip(currentServerTime, "Lot Sizing / Filter", lotSkipReason);
         return;
      }

      // 8. Place Limit Order!
      string execErr = "";
      ulong orderTicket = 0;
      string comment = StringFormat("LS_%s_%s", m_symbol, m_chosenPattern.type);

      if(CTradeExecution::PlaceLimitOrder(m_symbol, isBull, m_entryPrice, m_slPrice,
                                          m_lotSize, InpMagicNumber, comment, orderTicket, execErr))
      {
         m_orderTicket = orderTicket;
         m_dailyTradesCount++;
         m_tradeMgr.RegisterPendingOrder(orderTicket, isBull, m_entryPrice, m_slPrice, m_sweepExtreme);

         if(m_execLogger != NULL)
         {
            ExecutionStageRecord logRec;
            ZeroMemory(logRec);
            logRec.timestamp      = currentServerTime;
            logRec.symbol         = m_symbol;
            logRec.dateStr        = TimeToString(currentServerTime, TIME_DATE);
            logRec.stage          = "ORDER_PLACED";
            logRec.asianHigh      = m_asianData.high;
            logRec.asianLow       = m_asianData.low;
            logRec.bias           = m_biasStr;
            logRec.tapTime        = m_tapTime;
            logRec.tapPrice       = m_tapPrice;
            logRec.sweepExtreme   = m_sweepExtreme;
            logRec.mssTime        = m_mssTime;
            logRec.mssTF          = m_mssTF;
            logRec.dispBody       = m_dispBody;
            logRec.fib618         = m_fib618;
            logRec.fib786         = m_fib786;
            logRec.fib700         = m_fib700;
            logRec.patternType    = m_chosenPattern.type;
            logRec.patternTF      = m_chosenPattern.tf;
            logRec.entryPrice     = m_entryPrice;
            logRec.stopLoss       = m_slPrice;
            logRec.lotSize        = m_lotSize;
            logRec.intendedRisk   = intendedRisk;
            logRec.actualRisk     = actualRisk;
            logRec.orderTicket    = m_orderTicket;
            logRec.note           = StringFormat("Limit order placed: #%I64u @ %.5f (SL: %.5f, Lots: %.2f) | IntendedRisk: $%.2f, ActualRisk: $%.2f",
                                                 orderTicket, m_entryPrice, m_slPrice, m_lotSize, intendedRisk, actualRisk);
            m_execLogger.LogStage(logRec);
         }

         m_state = STATE_WAIT_ENTRY_FILL;
         m_lastStatusMessage = StringFormat("Limit #%I64u Placed @ %.5f", orderTicket, m_entryPrice);
      }
      else
      {
         m_state = STATE_DONE_FOR_DAY;
         m_lastStatusMessage = StringFormat("Order Failed: %s", execErr);
         LogSkip(currentServerTime, "Order Placement Failed", execErr);
      }
   }

   //--- State 4: WAIT_ENTRY_FILL -> Watch for limit fill or invalidation
   void ProcessStateWaitEntryFill(datetime currentServerTime, datetime kzEndServer)
   {
      string actionDesc = "";
      int res = m_tradeMgr.CheckPendingOrder(currentServerTime, kzEndServer, actionDesc);

      if(res == 1) // Filled!
      {
         m_posTicket  = m_tradeMgr.GetPosTicket();
         m_state      = STATE_MANAGING_TRADE;
         m_lastStatusMessage = StringFormat("Filled Position #%I64u", m_posTicket);

         m_fillTime   = currentServerTime;
         m_cachedTP1  = m_tradeMgr.GetTP1Price();
         m_cachedTP2  = m_tradeMgr.GetTP2Price();
         m_tp1HitFlag = false;
         m_setupJson  = BuildSetupJson();

         int dirVal = (m_m3Bias == M3_BIAS_BULLISH ? 0 : 1);
         LogTradeEvent(m_posTicket, m_symbol, dirVal, m_entryPrice, m_slPrice,
                       m_cachedTP1, m_cachedTP2, m_lotSize, 0.0, "OPEN",
                       m_fillTime, 0.0, 0, "OPEN", 0, 0, 0, m_setupJson);

         if(m_execLogger != NULL)
         {
            ExecutionStageRecord logRec;
            ZeroMemory(logRec);
            logRec.timestamp   = currentServerTime;
            logRec.symbol      = m_symbol;
            logRec.dateStr     = TimeToString(currentServerTime, TIME_DATE);
            logRec.stage       = "ORDER_FILLED";
            logRec.orderTicket = m_orderTicket;
            logRec.posTicket   = m_posTicket;
            logRec.fillTime    = currentServerTime;
            logRec.fillPrice   = m_entryPrice;
            logRec.note        = actionDesc;
            m_execLogger.LogStage(logRec);
         }
      }
      else if(res == -1) // Cancelled (Sweep extreme breached or 24:00 reached)
      {
         m_state = STATE_DONE_FOR_DAY;
         m_lastStatusMessage = StringFormat("Order Cancelled: %s", actionDesc);

         if(m_execLogger != NULL)
         {
            ExecutionStageRecord logRec;
            ZeroMemory(logRec);
            logRec.timestamp   = currentServerTime;
            logRec.symbol      = m_symbol;
            logRec.dateStr     = TimeToString(currentServerTime, TIME_DATE);
            logRec.stage       = "ORDER_CANCELLED";
            logRec.orderTicket = m_orderTicket;
            logRec.note        = actionDesc;
            m_execLogger.LogStage(logRec);
         }
      }
   }

   //--- State 5: MANAGING_TRADE -> TP1 75% at 1:2 & BE, TP2 25% at 1:3
   void ProcessStateManagingTrade(datetime currentServerTime)
   {
      string actionDesc = "";
      bool stillActive = m_tradeMgr.ManagePosition(actionDesc);

      if(!stillActive)
      {
         m_state = STATE_DONE_FOR_DAY;
         m_lastStatusMessage = actionDesc;

         double realizedPnl = 0.0;
         double exitPrice   = 0.0;
         datetime exitTime  = currentServerTime;
         if(m_posTicket > 0 && HistorySelectByPosition((long)m_posTicket))
         {
            int deals = HistoryDealsTotal();
            for(int d = 0; d < deals; d++)
            {
               ulong dTicket = HistoryDealGetTicket(d);
               if(dTicket > 0)
               {
                  realizedPnl += HistoryDealGetDouble(dTicket, DEAL_PROFIT) +
                                 HistoryDealGetDouble(dTicket, DEAL_SWAP) +
                                 HistoryDealGetDouble(dTicket, DEAL_COMMISSION);
                  long dEntry = HistoryDealGetInteger(dTicket, DEAL_ENTRY);
                  if(dEntry == DEAL_ENTRY_OUT || dEntry == DEAL_ENTRY_INOUT)
                  {
                     double p = HistoryDealGetDouble(dTicket, DEAL_PRICE);
                     datetime dt = (datetime)HistoryDealGetInteger(dTicket, DEAL_TIME);
                     if(p > 0.0) exitPrice = p;
                     if(dt > 0)  exitTime  = dt;
                  }
               }
            }
         }
         int tp1Hit = (m_tp1HitFlag || StringFind(actionDesc, "TP1") >= 0) ? 1 : 0;
         int tp2Hit = (StringFind(actionDesc, "Hit TP2") >= 0) ? 1 : 0;
         int slHit  = (StringFind(actionDesc, "stopped out") >= 0 || realizedPnl < 0.0) ? 1 : 0;
         string closeReason = "CLOSED";
         if(tp2Hit == 1)                closeReason = "TP2";
         else if(tp1Hit == 1 && slHit == 0) closeReason = "TP1";
         else if(slHit == 1)            closeReason = "SL";
         else if(MathAbs(realizedPnl) < 0.05) closeReason = "BE";

         if(exitPrice <= 0.0)
         {
            if(tp2Hit == 1 && m_cachedTP2 > 0.0) exitPrice = m_cachedTP2;
            else if(tp1Hit == 1 && m_cachedTP1 > 0.0) exitPrice = m_cachedTP1;
         }

         int dirVal = (m_m3Bias == M3_BIAS_BULLISH ? 0 : 1);
         LogTradeEvent(m_posTicket, m_symbol, dirVal, m_entryPrice, m_slPrice,
                       m_cachedTP1, m_cachedTP2, m_lotSize, realizedPnl, "CLOSED",
                       m_fillTime, exitPrice, exitTime, closeReason, tp1Hit, tp2Hit, slHit, m_setupJson);

         if(m_execLogger != NULL)
         {
            ExecutionStageRecord logRec;
            ZeroMemory(logRec);
            logRec.timestamp  = currentServerTime;
            logRec.symbol     = m_symbol;
            logRec.dateStr    = TimeToString(currentServerTime, TIME_DATE);
            logRec.stage      = "POSITION_CLOSED";
            logRec.posTicket  = m_posTicket;
            logRec.closeTime  = currentServerTime;
            logRec.note       = actionDesc;
            m_execLogger.LogStage(logRec);
         }
      }
      else if(StringFind(actionDesc, "Hit TP1") >= 0)
      {
         m_lastStatusMessage = "TP1 Hit: 75% Closed & BE Active";
         m_tp1HitFlag = true;

         int dirVal = (m_m3Bias == M3_BIAS_BULLISH ? 0 : 1);
         LogTradeEvent(m_posTicket, m_symbol, dirVal, m_entryPrice, m_entryPrice,
                       m_cachedTP1, m_cachedTP2, m_lotSize, 0.0, "OPEN",
                       m_fillTime, 0.0, 0, "TP1_HIT_BE", 1, 0, 0, m_setupJson);

         if(m_execLogger != NULL)
         {
            ExecutionStageRecord logRec;
            ZeroMemory(logRec);
            logRec.timestamp  = currentServerTime;
            logRec.symbol     = m_symbol;
            logRec.dateStr    = TimeToString(currentServerTime, TIME_DATE);
            logRec.stage      = "MODIFICATION_BE";
            logRec.posTicket  = m_posTicket;
            logRec.modTime    = currentServerTime;
            logRec.modAction  = actionDesc;
            logRec.note       = actionDesc;
            m_execLogger.LogStage(logRec);
         }
      }
   }

   //--- Helper to build JSON confluence snapshot for trade reports (telemetry only)
   string BuildSetupJson()
   {
      int d = (m_cfg.digits > 0 ? m_cfg.digits : 5);
      string poiType = CM4HTFPOIEngine::ZoneTypeToString(m_tappedZone.type);
      return StringFormat(
         "{\"bias\":\"%s\",\"asianHigh\":%.*f,\"asianLow\":%.*f,\"eq500\":%.*f,"
         "\"poiType\":\"%s\",\"poiTf\":\"%s\",\"poiTop\":%.*f,\"poiBottom\":%.*f,"
         "\"tapTime\":%I64d,\"tapPrice\":%.*f,\"sweepExtreme\":%.*f,"
         "\"mssTf\":\"%s\",\"mssTime\":%I64d,\"mssPrice\":%.*f,\"dispBody\":%.*f,"
         "\"fib618\":%.*f,\"fib700\":%.*f,\"fib786\":%.*f,"
         "\"patternType\":\"%s\",\"patternTf\":\"%s\"}",
         m_biasStr, d, m_asianData.high, d, m_asianData.low, d, m_eq500,
         poiType, m_tappedZone.timeframe, d, m_tappedZone.topPrice, d, m_tappedZone.bottomPrice,
         (long)m_tapTime, d, m_tapPrice, d, m_sweepExtreme,
         m_mssTF, (long)m_mssTime, d, m_mssPrice, d, m_dispBody,
         d, m_fib618, d, m_fib700, d, m_fib786,
         m_chosenPattern.type, m_chosenPattern.tf);
   }

   //--- Helper to log a skipped trade event
   void LogSkip(datetime currentServerTime, string skipReason, string note)
   {
      if(m_execLogger != NULL)
      {
         ExecutionStageRecord logRec;
         ZeroMemory(logRec);
         logRec.timestamp  = currentServerTime;
         logRec.symbol     = m_symbol;
         logRec.dateStr    = TimeToString(currentServerTime, TIME_DATE);
         logRec.stage      = "TRADE_SKIPPED";
         logRec.asianHigh  = m_asianData.high;
         logRec.asianLow   = m_asianData.low;
         logRec.bias       = m_biasStr;
         logRec.skipReason = skipReason;
         logRec.note       = note;
         m_execLogger.LogStage(logRec);
      }
   }
};
