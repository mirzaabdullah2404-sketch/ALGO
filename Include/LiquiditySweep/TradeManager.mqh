//+------------------------------------------------------------------+
//|                                                 TradeManager.mqh |
//|          Session-Based Multi-Asset Liquidity Sweep Strategy v2.4 |
//|          Module 10: Trade Management, Partials, BE & Target Exits|
//|                                  Copyright 2026, Quant Developer |
//+------------------------------------------------------------------+
#property copyright "Quant Developer"
#property link      ""
#property strict

#include "Defines.mqh"
#include "Inputs.mqh"
#include "TradeExecution.mqh"

//+------------------------------------------------------------------+
//| Trade Manager Class                                              |
//+------------------------------------------------------------------+
class CTradeManager
{
private:
   string         m_symbol;
   ulong          m_magic;
   ulong          m_orderTicket;
   ulong          m_posTicket;
   bool           m_isBullish;
   double         m_entryPrice;
   double         m_initialSL;
   double         m_riskDist;
   double         m_tp1Price;
   double         m_tp2Price;
   double         m_sweepExtreme;
   bool           m_partialClosed;
   bool           m_breakevenSet;
   bool           m_stoppedOutToday;

public:
   CTradeManager() : m_symbol(""), m_magic(0), m_orderTicket(0), m_posTicket(0),
                     m_isBullish(false), m_entryPrice(0.0), m_initialSL(0.0),
                     m_riskDist(0.0), m_tp1Price(0.0), m_tp2Price(0.0),
                     m_sweepExtreme(0.0), m_partialClosed(false),
                     m_breakevenSet(false), m_stoppedOutToday(false) {}

   void Init(string symbol, ulong magic)
   {
      m_symbol          = symbol;
      m_magic           = magic;
      Reset();
   }

   void Reset()
   {
      m_orderTicket     = 0;
      m_posTicket       = 0;
      m_isBullish       = false;
      m_entryPrice      = 0.0;
      m_initialSL       = 0.0;
      m_riskDist        = 0.0;
      m_tp1Price        = 0.0;
      m_tp2Price        = 0.0;
      m_sweepExtreme    = 0.0;
      m_partialClosed   = false;
      m_breakevenSet    = false;
   }

   void DailyReset()
   {
      Reset();
      m_stoppedOutToday = false;
   }

   bool IsStoppedOutToday() const { return m_stoppedOutToday; }
   ulong GetOrderTicket() const   { return m_orderTicket; }
   ulong GetPosTicket() const     { return m_posTicket; }
   bool IsBullish() const         { return m_isBullish; }
   double GetEntryPrice() const   { return m_entryPrice; }
   double GetInitialSL() const    { return m_initialSL; }
   double GetTP1Price() const     { return m_tp1Price; }
   double GetTP2Price() const     { return m_tp2Price; }
   bool IsPartialClosed() const   { return m_partialClosed; }
   bool IsBreakevenSet() const    { return m_breakevenSet; }

   //--- Attach an existing live position (carryover across daily reset or EA restart)
   void AttachExistingPosition(ulong posTicket, bool isBullish, double entryPrice, double initialSL,
                               double tp1Price, double tp2Price, bool partialClosed, bool breakevenSet)
   {
      m_orderTicket   = posTicket;
      m_posTicket     = posTicket;
      m_isBullish     = isBullish;
      m_entryPrice    = entryPrice;
      m_initialSL     = initialSL;
      m_riskDist      = MathAbs(entryPrice - initialSL);
      m_tp1Price      = tp1Price;
      m_tp2Price      = tp2Price;
      m_sweepExtreme  = initialSL;
      m_partialClosed = partialClosed;
      m_breakevenSet  = breakevenSet;
   }

   //--- Register newly placed pending limit order
   void RegisterPendingOrder(ulong orderTicket, bool isBullish, double entryPrice, double slPrice, double sweepExtreme)
   {
      m_orderTicket     = orderTicket;
      m_posTicket       = 0;
      m_isBullish       = isBullish;
      m_entryPrice      = entryPrice;
      m_initialSL       = slPrice;
      m_riskDist        = MathAbs(entryPrice - slPrice);
      m_sweepExtreme    = sweepExtreme;
      m_partialClosed   = false;
      m_breakevenSet    = false;

      int digits = (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS);
      m_tp1Price = (isBullish ? (entryPrice + InpTP1_RR * m_riskDist) : (entryPrice - InpTP1_RR * m_riskDist));
      m_tp2Price = (isBullish ? (entryPrice + InpTP2_RR * m_riskDist) : (entryPrice - InpTP2_RR * m_riskDist));
      m_tp1Price = NormalizeDouble(m_tp1Price, digits);
      m_tp2Price = NormalizeDouble(m_tp2Price, digits);
   }

   //--- Monitor Pending Order: Check Fill or Cancellation
   // Returns: 0 = Still Pending, 1 = Filled, -1 = Cancelled
   int CheckPendingOrder(datetime currentServerTime, datetime kzEndTime, string &actionDesc)
   {
      actionDesc = "";
      if(m_orderTicket == 0) return 0;

      // 1. Check if Order Filled
      if(m_posTicket == 0)
      {
         // Scan active positions for matching magic and symbol
         int totalPos = PositionsTotal();
         for(int i = 0; i < totalPos; i++)
         {
            ulong pTicket = PositionGetTicket(i);
            if(pTicket > 0 && PositionGetString(POSITION_SYMBOL) == m_symbol &&
               PositionGetInteger(POSITION_MAGIC) == (long)m_magic)
            {
               m_posTicket = pTicket;
               actionDesc = StringFormat("Pending limit order #%I64u filled as Position #%I64u", m_orderTicket, m_posTicket);
               PrintFormat("[FILL CONFIRMED] %s %s", m_symbol, actionDesc);
               return 1;
            }
         }
      }
      else
      {
         return 1; // Already managing filled position
      }

      // 2. Check Cancellation Rules (Step 8):
      // "Cancel the pending order if price closes back beyond the sweep extreme, or at 24:00 server time."
      if(currentServerTime >= kzEndTime)
      {
         string err = "";
         if(CTradeExecution::CancelPendingOrder(m_orderTicket, "24:00 Server Time Kill Zone Ended", err) || !OrderSelect(m_orderTicket))
         {
            actionDesc = "Cancelled at 24:00 server time";
            m_orderTicket = 0;
            return -1;
         }
         // Market closed during rollover: keep order tracked so caller cancels once market reopens
         actionDesc = "Pending cancel retry (market closed)";
         return 0;
      }

      // Check candle close beyond sweep extreme on 1M
      MqlRates m1Rates[];
      ArraySetAsSeries(m1Rates, true);
      if(CopyRates(m_symbol, PERIOD_M1, 0, 2, m1Rates) >= 2)
      {
         // Check completed closed bar (shift 1)
         bool violated = (m_isBullish ? (m1Rates[1].close < m_sweepExtreme) : (m1Rates[1].close > m_sweepExtreme));
         if(violated)
         {
            string err = "";
            string reason = StringFormat("Candle close (%.5f) breached sweep extreme (%.5f)", m1Rates[1].close, m_sweepExtreme);
            if(CTradeExecution::CancelPendingOrder(m_orderTicket, reason, err) || !OrderSelect(m_orderTicket))
            {
               actionDesc = reason;
               m_orderTicket = 0;
               return -1;
            }
            return 0;
         }
      }

      return 0; // Still pending
   }

   //--- Manage Active Filled Position: TP1 (75% at 1:2 R:R & BE), TP2 (25% at 1:3 R:R), SL hit
   // Returns: true if position is still active, false if position closed
   bool ManagePosition(string &actionDesc)
   {
      actionDesc = "";
      if(m_posTicket == 0) return false;

      // 1. Verify if Position Still Exists
      if(!PositionSelectByTicket(m_posTicket))
      {
         // Position has closed (either by SL, TP, or broker)
         actionDesc = StringFormat("Position #%I64u closed", m_posTicket);

         // Check deal history across full position lifetime (works for overnight carryover trades)
         if(HistorySelectByPosition((long)m_posTicket))
         {
            int dTotal = HistoryDealsTotal();
            double totalPnl = 0.0;
            double lastExitPrice = 0.0;
            bool hadLoss = false;
            for(int d = 0; d < dTotal; d++)
            {
               ulong dTicket = HistoryDealGetTicket(d);
               if(dTicket > 0 && HistoryDealGetInteger(dTicket, DEAL_POSITION_ID) == (long)m_posTicket)
               {
                  long entryType = HistoryDealGetInteger(dTicket, DEAL_ENTRY);
                  if(entryType == DEAL_ENTRY_OUT || entryType == DEAL_ENTRY_INOUT)
                  {
                     double pnl = HistoryDealGetDouble(dTicket, DEAL_PROFIT);
                     pnl += HistoryDealGetDouble(dTicket, DEAL_SWAP);
                     pnl += HistoryDealGetDouble(dTicket, DEAL_COMMISSION);
                     totalPnl += pnl;
                     lastExitPrice = HistoryDealGetDouble(dTicket, DEAL_PRICE);
                     if(pnl < 0.0) hadLoss = true;
                  }
               }
            }

            if(hadLoss && totalPnl < 0.0)
            {
               m_stoppedOutToday = true;
               actionDesc = StringFormat("Position #%I64u stopped out (Loss: $%.2f). No re-entry allowed today.",
                                         m_posTicket, totalPnl);
               PrintFormat("[STOPPED OUT] %s %s", m_symbol, actionDesc);
            }
            else if(m_partialClosed)
            {
               actionDesc = StringFormat("Position #%I64u closed (TP1 hit, runner closed @ %.5f, Net PnL: $%.2f)",
                                         m_posTicket, lastExitPrice, totalPnl);
               PrintFormat("[CLOSED RUNNER] %s %s", m_symbol, actionDesc);
            }
            else
            {
               actionDesc = StringFormat("Position #%I64u closed (Exit @ %.5f, Net PnL: $%.2f)",
                                         m_posTicket, lastExitPrice, totalPnl);
               PrintFormat("[POSITION CLOSED] %s %s", m_symbol, actionDesc);
            }
         }

         Reset();
         return false;
      }

      // 2. Position is active: Evaluate Targets
      double bid = SymbolInfoDouble(m_symbol, SYMBOL_BID);
      double ask = SymbolInfoDouble(m_symbol, SYMBOL_ASK);
      double currentPrice = (m_isBullish ? bid : ask);

      // Target 1: 1:2 R:R -> Close 75% and move Stop to Breakeven
      if(!m_partialClosed)
      {
         bool hitTP1 = (m_isBullish ? (bid >= m_tp1Price) : (ask <= m_tp1Price));
         if(hitTP1)
         {
            double curVol = PositionGetDouble(POSITION_VOLUME);
            double step   = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_STEP);
            double minLot = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MIN);
            if(step <= 0.0) step = 0.01;

            double rawCloseVol = curVol * (InpPartialClosePercent / 100.0);
            double closeVol = MathFloor(rawCloseVol / step) * step;
            if(closeVol < minLot) closeVol = minLot;

            // If remaining volume would be below minLot (e.g. 0.01 lot order), close entire position
            if(curVol - closeVol < minLot)
               closeVol = curVol;

            string err = "";
            if(CTradeExecution::ClosePositionPartial(m_posTicket, m_symbol, closeVol, err))
            {
               m_partialClosed = true;
               actionDesc = StringFormat("Hit TP1 (1:%.1f R:R @ %.*f): Closed %.2f lots",
                                         InpTP1_RR, (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS), m_tp1Price, closeVol);

               // If position is still open (runner remains), move Stop Loss to Breakeven
               if(PositionSelectByTicket(m_posTicket))
               {
                  string modErr = "";
                  if(CTradeExecution::ModifyPositionSL(m_posTicket, m_symbol, m_entryPrice, modErr))
                  {
                     m_breakevenSet = true;
                     actionDesc += " & Stop moved to Breakeven";
                  }
               }
               else
               {
                  actionDesc += " (Full position closed at TP1)";
               }
               return true;
            }
         }
      }

      // Target 2: InpTP2_RR -> Close Remaining 25% Position
      if(m_partialClosed)
      {
         bool hitTP2 = (m_isBullish ? (bid >= m_tp2Price) : (ask <= m_tp2Price));
         if(hitTP2)
         {
            string err = "";
            string comment = StringFormat("TP2 (1:%.1f R:R Hit)", InpTP2_RR);
            if(CTradeExecution::ClosePositionFull(m_posTicket, m_symbol, comment, err))
            {
               actionDesc = StringFormat("Hit TP2 (1:%.1f R:R @ %.*f): Full close of remaining runner",
                                         InpTP2_RR, (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS), m_tp2Price);
               Reset();
               return false;
            }
         }
      }

      return true;
   }
};
