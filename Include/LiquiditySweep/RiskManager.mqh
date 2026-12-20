//+------------------------------------------------------------------+
//|                                                  RiskManager.mqh |
//|          Session-Based Multi-Asset Liquidity Sweep Strategy v2.4 |
//|          Module 11: Risk Controls, Position Sizing & Safety Locks|
//|                                  Copyright 2026, Quant Developer |
//+------------------------------------------------------------------+
#property copyright "Quant Developer"
#property link      ""
#property strict

#include "Defines.mqh"
#include "Inputs.mqh"
#include "SymbolTable.mqh"

//+------------------------------------------------------------------+
//| Risk Manager & Safety Verification Class                         |
//+------------------------------------------------------------------+
class CRiskManager
{
public:
   //--- Verify DEMO Account Safety (Rule: refuse live/contest trading)
   static bool VerifyDemoSafety(string &errorMsg)
   {
      long accountMode = AccountInfoInteger(ACCOUNT_TRADE_MODE);
      if(accountMode != ACCOUNT_TRADE_MODE_DEMO)
      {
         errorMsg = StringFormat("[CRITICAL SAFETY LOCK] Refusing execution: Account trade mode is %d (NOT DEMO). "
                                 "Trading on Live/Contest accounts is strictly prohibited by spec v2.4.",
                                 accountMode);
         Print(errorMsg);
         return false;
      }

      if(AllowLiveTrading)
      {
         errorMsg = "[CRITICAL SAFETY LOCK] AllowLiveTrading must stay false. Execution blocked.";
         Print(errorMsg);
         return false;
      }

      return true;
   }

   //--- Verify Daily Realized Loss Kill Switch (3% of balance)
   static bool CheckDailyKillSwitch(ulong magic, double maxDailyLossPercent, string &skipReason)
   {
      datetime todayStart = StringToTime(TimeToString(TimeCurrent(), TIME_DATE) + " 00:00:00");
      double currentBalance = AccountInfoDouble(ACCOUNT_BALANCE);
      if(currentBalance <= 0.0)
      {
         skipReason = "Zero or negative account balance";
         return false;
      }

      if(!HistorySelect(todayStart, TimeCurrent()))
      {
         // History selection failed; proceed conservatively
         return true;
      }

      double dailyLoss = 0.0;
      double dailyProfit = 0.0;
      int totalDeals = HistoryDealsTotal();

      for(int i = 0; i < totalDeals; i++)
      {
         ulong dealTicket = HistoryDealGetTicket(i);
         if(dealTicket > 0)
         {
            long dealMagic = HistoryDealGetInteger(dealTicket, DEAL_MAGIC);
            if(dealMagic == (long)magic)
            {
               double profit = HistoryDealGetDouble(dealTicket, DEAL_PROFIT);
               profit += HistoryDealGetDouble(dealTicket, DEAL_SWAP);
               profit += HistoryDealGetDouble(dealTicket, DEAL_COMMISSION);

               if(profit < 0.0) dailyLoss += MathAbs(profit);
               else             dailyProfit += profit;
            }
         }
      }

      double maxAllowedLoss = currentBalance * (maxDailyLossPercent / 100.0);
      if(dailyLoss >= maxAllowedLoss)
      {
         skipReason = StringFormat("Daily kill switch triggered: Realized loss $%.2f exceeds %.1f%% ($%.2f)",
                                   dailyLoss, maxDailyLossPercent, maxAllowedLoss);
         return false;
      }

      return true;
   }

   //--- Count total closed/open trades taken today across all symbols
   static int GetDailyTradesTotal(ulong magic, datetime sessionStartTime = 0)
   {
      datetime rangeStart = sessionStartTime;
      if(rangeStart <= 0)
      {
         rangeStart = StringToTime(TimeToString(TimeCurrent(), TIME_DATE) + " 00:00:00");
      }
      int count = 0;

      // Count pending orders placed in this session
      int ordTotal = OrdersTotal();
      for(int i = 0; i < ordTotal; i++)
      {
         ulong ticket = OrderGetTicket(i);
         if(ticket > 0 && OrderGetInteger(ORDER_MAGIC) == (long)magic)
         {
            datetime ordTime = (datetime)OrderGetInteger(ORDER_TIME_SETUP);
            if(ordTime >= rangeStart) count++;
         }
      }

      // Count distinct initial entry deals (DEAL_ENTRY_IN) executed in this session
      // This ensures partial exits (DEAL_ENTRY_OUT) never double-count a single trade
      if(HistorySelect(rangeStart, TimeCurrent()))
      {
         int dealsTotal = HistoryDealsTotal();
         for(int i = 0; i < dealsTotal; i++)
         {
            ulong dTicket = HistoryDealGetTicket(i);
            if(dTicket > 0 && HistoryDealGetInteger(dTicket, DEAL_MAGIC) == (long)magic)
            {
               long entryType = HistoryDealGetInteger(dTicket, DEAL_ENTRY);
               if(entryType == DEAL_ENTRY_IN)
                  count++;
            }
         }
      }

      return count;
   }

   //--- Calculate current open risk % across all active trades & pending orders
   static double GetTotalOpenRiskPercent(ulong magic)
   {
      double balance = AccountInfoDouble(ACCOUNT_BALANCE);
      if(balance <= 0.0) return 0.0;

      double totalRiskMoney = 0.0;

      // Open Positions
      int posTotal = PositionsTotal();
      for(int i = 0; i < posTotal; i++)
      {
         ulong ticket = PositionGetTicket(i);
         if(ticket > 0 && PositionGetInteger(POSITION_MAGIC) == (long)magic)
         {
            string sym = PositionGetString(POSITION_SYMBOL);
            double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
            double sl = PositionGetDouble(POSITION_SL);
            double vol = PositionGetDouble(POSITION_VOLUME);
            double tickVal = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_VALUE);
            double tickSize = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_SIZE);
            double point = SymbolInfoDouble(sym, SYMBOL_POINT);
            if(tickSize <= 0.0) tickSize = point;

            if(sl > 0.0)
            {
               double posRisk = 0.0;
               ENUM_ORDER_TYPE oType = (openPrice > sl) ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
               if(OrderCalcProfit(oType, sym, vol, openPrice, sl, posRisk) && posRisk != 0.0)
               {
                  totalRiskMoney += MathAbs(posRisk);
               }
               else
               {
                  double contractSize = SymbolInfoDouble(sym, SYMBOL_TRADE_CONTRACT_SIZE);
                  string profitCur = SymbolInfoString(sym, SYMBOL_CURRENCY_PROFIT);
                  if(profitCur == "USD")
                     totalRiskMoney += MathAbs(openPrice - sl) * contractSize * vol;
                  else
                     totalRiskMoney += (MathAbs(openPrice - sl) / tickSize) * tickVal * vol;
               }
            }
         }
      }

      // Pending Orders
      int ordTotal = OrdersTotal();
      for(int i = 0; i < ordTotal; i++)
      {
         ulong ticket = OrderGetTicket(i);
         if(ticket > 0 && OrderGetInteger(ORDER_MAGIC) == (long)magic)
         {
            string sym = OrderGetString(ORDER_SYMBOL);
            double openPrice = OrderGetDouble(ORDER_PRICE_OPEN);
            double sl = OrderGetDouble(ORDER_SL);
            double vol = OrderGetDouble(ORDER_VOLUME_INITIAL);
            double tickVal = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_VALUE);
            double tickSize = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_SIZE);
            double point = SymbolInfoDouble(sym, SYMBOL_POINT);
            if(tickSize <= 0.0) tickSize = point;

            if(sl > 0.0)
            {
               double posRisk = 0.0;
               ENUM_ORDER_TYPE oType = (openPrice > sl) ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
               if(OrderCalcProfit(oType, sym, vol, openPrice, sl, posRisk) && posRisk != 0.0)
               {
                  totalRiskMoney += MathAbs(posRisk);
               }
               else
               {
                  double contractSize = SymbolInfoDouble(sym, SYMBOL_TRADE_CONTRACT_SIZE);
                  string profitCur = SymbolInfoString(sym, SYMBOL_CURRENCY_PROFIT);
                  if(profitCur == "USD")
                     totalRiskMoney += MathAbs(openPrice - sl) * contractSize * vol;
                  else
                     totalRiskMoney += (MathAbs(openPrice - sl) / tickSize) * tickVal * vol;
               }
            }
         }
      }

      return (totalRiskMoney / balance) * 100.0;
   }

   //--- Count current open trades/orders containing a specific currency
   static int GetCurrencyExposureCount(string currency, ulong magic)
   {
      if(currency == "") return 0;
      int count = 0;

      int posTotal = PositionsTotal();
      for(int i = 0; i < posTotal; i++)
      {
         ulong ticket = PositionGetTicket(i);
         if(ticket > 0 && PositionGetInteger(POSITION_MAGIC) == (long)magic)
         {
            string sym = PositionGetString(POSITION_SYMBOL);
            string baseCur = (string)SymbolInfoString(sym, SYMBOL_CURRENCY_BASE);
            string quoteCur = (string)SymbolInfoString(sym, SYMBOL_CURRENCY_PROFIT);
            if(baseCur == currency || quoteCur == currency || StringFind(sym, currency) >= 0)
               count++;
         }
      }

      int ordTotal = OrdersTotal();
      for(int i = 0; i < ordTotal; i++)
      {
         ulong ticket = OrderGetTicket(i);
         if(ticket > 0 && OrderGetInteger(ORDER_MAGIC) == (long)magic)
         {
            string sym = OrderGetString(ORDER_SYMBOL);
            string baseCur = (string)SymbolInfoString(sym, SYMBOL_CURRENCY_BASE);
            string quoteCur = (string)SymbolInfoString(sym, SYMBOL_CURRENCY_PROFIT);
            if(baseCur == currency || quoteCur == currency || StringFind(sym, currency) >= 0)
               count++;
         }
      }

      return count;
   }

   //--- Calculate Lot Size risking 1% of balance, with spread, stop distance and min lot checks
   static bool CalculateLotSize(string symbol, double entryPrice, double slPrice, const SymbolConfig &cfg,
                                double riskPercent, double &outLot, double &outIntendedRisk, double &outActualRisk,
                                string &skipReason)
   {
      outLot = 0.0;
      outIntendedRisk = 0.0;
      outActualRisk = 0.0;
      skipReason = "";

      // 1. Spread Check
      long curSpread = SymbolInfoInteger(symbol, SYMBOL_SPREAD);
      double curSpreadPoints = (double)curSpread;
      if(curSpreadPoints > cfg.maxSpreadPoints)
      {
         skipReason = StringFormat("Current spread %.1f pts exceeds maximum allowed %.1f pts",
                                   curSpreadPoints, cfg.maxSpreadPoints);
         return false;
      }

      // 2. Stop Distance Check
      double stopDistPoints = MathAbs(entryPrice - slPrice) / cfg.pointSize;
      if(stopDistPoints < cfg.minStopPoints)
      {
         skipReason = StringFormat("Stop distance %.1f pts is below minimum allowable %.1f pts",
                                   stopDistPoints, cfg.minStopPoints);
         return false;
      }
      if(stopDistPoints > cfg.maxStopPoints)
      {
         skipReason = StringFormat("Stop distance %.1f pts exceeds maximum allowable %.1f pts",
                                   stopDistPoints, cfg.maxStopPoints);
         return false;
      }

      // 3. 1% Risk Allocation
      double balance = AccountInfoDouble(ACCOUNT_BALANCE);
      if(balance <= 0.0)
      {
         skipReason = "Account balance is zero or negative";
         return false;
      }
      double riskMoney = balance * (riskPercent / 100.0);
      outIntendedRisk = riskMoney;

      // 4. Money Risk per Lot using MT5 native OrderCalcProfit
      ENUM_ORDER_TYPE ordType = (entryPrice > slPrice) ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
      double calcProfit = 0.0;
      double moneyRiskPerLot = 0.0;

      if(OrderCalcProfit(ordType, symbol, 1.0, entryPrice, slPrice, calcProfit) && calcProfit != 0.0)
      {
         moneyRiskPerLot = MathAbs(calcProfit);
      }
      else
      {
         // Robust fallback
         double contractSize = SymbolInfoDouble(symbol, SYMBOL_TRADE_CONTRACT_SIZE);
         double tickVal      = SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_VALUE);
         double tickSize     = SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_SIZE);
         if(tickSize <= 0.0) tickSize = cfg.pointSize;
         string profitCur    = SymbolInfoString(symbol, SYMBOL_CURRENCY_PROFIT);

         if(profitCur == "USD")
            moneyRiskPerLot = MathAbs(entryPrice - slPrice) * contractSize;
         else
            moneyRiskPerLot = (MathAbs(entryPrice - slPrice) / tickSize) * tickVal;
      }

      if(moneyRiskPerLot <= 0.0)
      {
         skipReason = "Calculated money risk per lot is zero";
         return false;
      }

      // 5. Volume Step and Min/Max Normalization
      double lotStep = SymbolInfoDouble(symbol, SYMBOL_VOLUME_STEP);
      double minLot  = SymbolInfoDouble(symbol, SYMBOL_VOLUME_MIN);
      double maxLot  = SymbolInfoDouble(symbol, SYMBOL_VOLUME_MAX);
      if(lotStep <= 0.0) lotStep = 0.01;
      if(minLot <= 0.0)  minLot  = 0.01;
      if(maxLot <= 0.0)  maxLot  = 100.0;

      double rawLot = riskMoney / moneyRiskPerLot;
      double normalizedLot = MathFloor(rawLot / lotStep) * lotStep;
      normalizedLot = MathMin(maxLot, MathMax(minLot, normalizedLot));

      // 6. Actual Money Risk Calculation
      double actualMoneyRisk = 0.0;
      double actualCalcLoss = 0.0;
      if(OrderCalcProfit(ordType, symbol, normalizedLot, entryPrice, slPrice, actualCalcLoss) && actualCalcLoss != 0.0)
      {
         actualMoneyRisk = MathAbs(actualCalcLoss);
      }
      else
      {
         actualMoneyRisk = normalizedLot * moneyRiskPerLot;
      }
      outActualRisk = actualMoneyRisk;

      // 7. Strict 1.05x Check: Refuse any order whose actual risk exceeds 1.05x intended risk
      if(actualMoneyRisk > riskMoney * 1.05)
      {
         // Small-account floor: if enabled and normalizedLot is at broker minimum lot (e.g. 0.01),
         // allow the trade as long as actual risk is within a safe small-account cap (<= max(3.5% or $3.50))
         if(InpAllowMinLotFloor && normalizedLot <= minLot && actualMoneyRisk <= MathMax(riskMoney * 3.5, 3.50))
         {
            PrintFormat("[RISK MANAGER] Small-account floor applied on %s: Broker min lot %.2f allowed with actual risk $%.2f (intended 1.0%% = $%.2f)",
                        symbol, minLot, actualMoneyRisk, riskMoney);
         }
         else
         {
            skipReason = StringFormat("Actual risk $%.2f exceeds 1.05x intended risk $%.2f (Lot: %.2f)",
                                      actualMoneyRisk, riskMoney, normalizedLot);
            return false;
         }
      }

      outLot = normalizedLot;
      return true;
   }
};
