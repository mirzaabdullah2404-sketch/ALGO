//+------------------------------------------------------------------+
//|                                                       Logger.mqh |
//|          Session-Based Multi-Asset Liquidity Sweep Strategy v2.1 |
//|                                  Copyright 2026, Quant Developer |
//+------------------------------------------------------------------+
#property copyright "Quant Developer"
#property link      ""
#property strict

#include "Defines.mqh"
#include "Inputs.mqh"
#include "TimeManager.mqh"

//+------------------------------------------------------------------+
//| Per-Symbol State Snapshot for Dashboard                          |
//+------------------------------------------------------------------+
struct SymbolDashboardRow
{
   string             symbol;
   ENUM_SYMBOL_STATE  state;
   double             asianHigh;
   double             asianLow;
   double             asianRangePoints;
   bool               asianLocked;
   bool               asianValid;
   ENUM_HTF_BIAS      bias;
   string             biasReason;
   int                zonesCount;
   int                dailyTrades;
   string             lastMessage;
};

//+------------------------------------------------------------------+
//| Strategy Logger & On-Chart Diagnostic Panel                      |
//+------------------------------------------------------------------+
class CStrategyLogger
{
private:
   CTimeManager       *m_timeMgr;
   string              m_subFolder;
   int                 m_activeRowIndex;

   //--- Panel graphical object names
   string              m_prefix;

public:
   CStrategyLogger() : m_timeMgr(NULL), m_subFolder("LiquiditySweep"), m_prefix("LSE_Panel_") {}
   ~CStrategyLogger()
   {
      RemovePanel();
   }

   void Init(CTimeManager *timeMgr)
   {
      m_timeMgr = timeMgr;
      FolderCreate(m_subFolder);
   }

   //--- Convert State Enum to String
   string StateToString(ENUM_SYMBOL_STATE state) const
   {
      switch(state)
      {
         case STATE_WAIT_ASIAN:      return "WAIT_ASIAN";
         case STATE_RANGE_LOCKED:    return "RANGE_LOCKED";
         case STATE_BIAS_SET:        return "BIAS_SET";
         case STATE_WAIT_ZONE_TAP:   return "WAIT_ZONE_TAP";
         case STATE_WAIT_MSS:        return "WAIT_MSS";
         case STATE_WAIT_ENTRY_FILL: return "WAIT_ENTRY_FILL";
         case STATE_MANAGING_TRADE:  return "MANAGING_TRADE";
         case STATE_DONE_FOR_DAY:    return "DONE_FOR_DAY";
         default:                    return "UNKNOWN";
      }
   }

   //--- Convert Bias Enum to String
   string BiasToString(ENUM_HTF_BIAS bias) const
   {
      switch(bias)
      {
         case BIAS_BULLISH: return "BULLISH";
         case BIAS_BEARISH: return "BEARISH";
         default:           return "NONE";
      }
   }

   //--- Log event to CSV and Terminal
   void LogEvent(string symbol, ENUM_SYMBOL_STATE state, double asianHigh, double asianLow,
                 ENUM_HTF_BIAS bias, string biasReason, int zonesCount, string tapEvent,
                 string mssEvent, string fibLevels, string chosenPattern, string orderDetails,
                 string skippedReason)
   {
      datetime serverTime = TimeCurrent();
      datetime nyTime     = (m_timeMgr != NULL ? m_timeMgr.ServerToNY(serverTime) : serverTime);

      string nyTimeStr     = TimeToString(nyTime, TIME_DATE|TIME_SECONDS);
      string serverTimeStr = TimeToString(serverTime, TIME_DATE|TIME_SECONDS);
      string stateStr      = StateToString(state);
      string biasStr       = BiasToString(bias);

      // Print to terminal journal
      PrintFormat("[LSE Log][%s][%s][NY: %s][Srv: %s] Bias: %s | Zones: %d | Event: %s | Skip: %s",
                  symbol, stateStr, nyTimeStr, serverTimeStr, biasStr, zonesCount,
                  (tapEvent != "" ? tapEvent : (mssEvent != "" ? mssEvent : chosenPattern)),
                  (skippedReason != "" ? skippedReason : "None"));

      if(!InpLogToCSV)
         return;

      // Extract date string for filename (YYYYMMDD based on NY cycle)
      MqlDateTime dt;
      TimeToStruct(nyTime, dt);
      string dateStr = StringFormat("%04d%02d%02d", dt.year, dt.mon, dt.day);
      string filename = StringFormat("%s\\Logs_%s_%s.csv", m_subFolder, symbol, dateStr);

      bool fileExists = FileIsExist(filename);
      int handle = FileOpen(filename, FILE_WRITE|FILE_READ|FILE_CSV|FILE_ANSI, ',');
      if(handle != INVALID_HANDLE)
      {
         FileSeek(handle, 0, SEEK_END);
         if(!fileExists || FileSize(handle) == 0)
         {
            // Write CSV Header
            FileWrite(handle,
                      "TimestampNY",
                      "TimestampServer",
                      "Symbol",
                      "State",
                      "AsianHigh",
                      "AsianLow",
                      "Bias",
                      "BiasReason",
                      "ZonesCount",
                      "TapEvent",
                      "MSSEvent",
                      "FibLevels",
                      "ChosenPattern",
                      "OrderDetails",
                      "SkippedReason");
         }

         // Write record
         FileWrite(handle,
                   nyTimeStr,
                   serverTimeStr,
                   symbol,
                   stateStr,
                   DoubleToString(asianHigh, 5),
                   DoubleToString(asianLow, 5),
                   biasStr,
                   biasReason,
                   IntegerToString(zonesCount),
                   tapEvent,
                   mssEvent,
                   fibLevels,
                   chosenPattern,
                   orderDetails,
                   skippedReason);

         FileClose(handle);
      }
   }

   //--- Update On-Chart Diagnostic Dashboard
   void UpdateDashboard(const SymbolDashboardRow &rows[], int rowCount, int totalDailyTrades, double totalOpenRisk)
   {
      if(!InpShowChartPanel)
      {
         RemovePanel();
         return;
      }

      datetime srv = TimeCurrent();
      datetime ny  = (m_timeMgr != NULL ? m_timeMgr.ServerToNY(srv) : srv);

      string text = "";
      text += "========================================================================================\n";
      text += "   SESSION-BASED MULTI-ASSET LIQUIDITY SWEEP STRATEGY v2.1\n";
      text += StringFormat("   NY Time: %s  |  Server Time: %s  |  Offset: %d hrs\n",
                           TimeToString(ny, TIME_DATE|TIME_SECONDS),
                           TimeToString(srv, TIME_DATE|TIME_SECONDS),
                           InpServerMinusNY_Hours);
      text += StringFormat("   Execution Mode: %s  |  Total Daily Trades: %d / %d  |  Total Risk: %.1f%% / %.1f%%\n",
                           (AllowLiveTrading ? "LIVE TRADING (ACTIVE)" : "DEMO / BACKTEST ONLY (LOCKED)"),
                           totalDailyTrades, InpMaxDailyTradesTotal,
                           totalOpenRisk, InpMaxTotalOpenRisk);
      text += "========================================================================================\n";
      text += StringFormat("%-9s | %-15s | %-10s | %-10s | %-8s | %-8s | %-6s | %-20s\n",
                           "Symbol", "State", "Asian High", "Asian Low", "RangePts", "Bias", "Zones", "Status");
      text += "----------------------------------------------------------------------------------------\n";

      for(int i = 0; i < rowCount; i++)
      {
         string stateStr = StateToString(rows[i].state);
         string biasStr  = BiasToString(rows[i].bias);
         string rangeStr = (rows[i].asianLocked ? StringFormat("%.1f", rows[i].asianRangePoints) : "Forming");

         text += StringFormat("%-9s | %-15s | %-10.5f | %-10.5f | %-8s | %-8s | %-6d | %-20s\n",
                              rows[i].symbol,
                              stateStr,
                              rows[i].asianHigh,
                              rows[i].asianLow,
                              rangeStr,
                              biasStr,
                              rows[i].zonesCount,
                              rows[i].lastMessage);
      }
      text += "========================================================================================\n";

      Comment(text);
   }

   void RemovePanel()
   {
      Comment("");
   }
};
