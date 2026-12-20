//+------------------------------------------------------------------+
//|                                           HistoricalDateTest.mq5 |
//|          Session-Based Multi-Asset Liquidity Sweep Strategy v2.1 |
//|                                  Copyright 2026, Quant Developer |
//+------------------------------------------------------------------+
#property copyright "Quant Developer"
#property link      ""
#property version   "1.00"
#property script_show_inputs

#include "..\Include\LiquiditySweep\Defines.mqh"
#include "..\Include\LiquiditySweep\Inputs.mqh"
#include "..\Include\LiquiditySweep\SymbolTable.mqh"
#include "..\Include\LiquiditySweep\TimeManager.mqh"
#include "..\Include\LiquiditySweep\AsianRange.mqh"
#include "..\Include\LiquiditySweep\HTFBias.mqh"
#include "..\Include\LiquiditySweep\FibPocket.mqh"
#include "..\Include\LiquiditySweep\HTFZones.mqh"

//--- Script Inputs
input datetime InpHistoricalDate   = D'2026.10.15 12:00'; // Historical Date to inspect (Server Time)
input string   InpHistoricalSymbol = "EURUSD";            // Symbol to inspect

//+------------------------------------------------------------------+
//| Script program start function                                    |
//+------------------------------------------------------------------+
void OnStart()
{
   Print("==================================================================");
   PrintFormat("   HISTORICAL DATE AUDIT: %s on %s   ", InpHistoricalSymbol, TimeToString(InpHistoricalDate, TIME_DATE|TIME_MINUTES));
   Print("==================================================================");

   CSymbolTable symbolTable;
   if(!symbolTable.Initialize(InpHistoricalSymbol))
   {
      PrintFormat("[ERROR] Symbol '%s' could not be initialized.", InpHistoricalSymbol);
      return;
   }

   SymbolConfig cfg;
   if(!symbolTable.GetConfig(InpHistoricalSymbol, cfg))
   {
      PrintFormat("[ERROR] Configuration for '%s' not found.", InpHistoricalSymbol);
      return;
   }

   CTimeManager timeMgr;

   // 1. Asian Range Calculation for that date
   datetime startServer, endServer, nyCycleMidnight;
   timeMgr.GetAsianRangeWindow(InpHistoricalDate, startServer, endServer, nyCycleMidnight);

   datetime asianStartNY = timeMgr.ServerToNY(startServer);
   datetime asianEndNY   = timeMgr.ServerToNY(endServer);

   PrintFormat("\n--- [M3 ASIAN RANGE] ---");
   PrintFormat("Trading Cycle NY Midnight : %s", TimeToString(nyCycleMidnight, TIME_DATE|TIME_MINUTES));
   PrintFormat("Asian Window (NY)         : %s to %s", TimeToString(asianStartNY, TIME_MINUTES), TimeToString(asianEndNY, TIME_MINUTES));
   PrintFormat("Asian Window (Server)     : %s to %s", TimeToString(startServer, TIME_DATE|TIME_MINUTES), TimeToString(endServer, TIME_DATE|TIME_MINUTES));

   MqlRates m15Rates[];
   ArraySetAsSeries(m15Rates, false);
   int m15Count = CopyRates(InpHistoricalSymbol, PERIOD_M15, startServer, endServer, m15Rates);

   double asianHigh = 0.0, asianLow = 0.0;
   if(m15Count < 12)
   {
      PrintFormat("Status: SKIPPED (Market not open for whole Asian window: %d bars found, min 12 required)", m15Count);
   }
   else
   {
      asianHigh = m15Rates[0].high;
      asianLow  = m15Rates[0].low;
      for(int i = 1; i < m15Count; i++)
      {
         if(m15Rates[i].high > asianHigh) asianHigh = m15Rates[i].high;
         if(m15Rates[i].low < asianLow)   asianLow  = m15Rates[i].low;
      }

      double rangePts = (asianHigh - asianLow) / cfg.pointSize;
      double rangePips = (cfg.pipSize > 0.0 ? (asianHigh - asianLow) / cfg.pipSize : 0.0);

      PrintFormat("Asian High : %.5f", asianHigh);
      PrintFormat("Asian Low  : %.5f", asianLow);
      PrintFormat("Range      : %.1f points (%.1f pips)", rangePts, rangePips);
      PrintFormat("Bounds     : Min %.1f pts, Max %.1f pts", cfg.minAsianRangePoints, cfg.maxAsianRangePoints);

      if(rangePts < cfg.minAsianRangePoints)
         Print("Validation : INVALID (Range too small -> Skip Day)");
      else if(rangePts > cfg.maxAsianRangePoints)
         Print("Validation : INVALID (Range too large -> Skip Day)");
      else
         Print("Validation : VALID & LOCKED");
   }

   // 2. HTF Bias Calculation
   PrintFormat("\n--- [M4 HTF BIAS] ---");
   CHTF_Bias htfBias;
   htfBias.Init(InpHistoricalSymbol);
   ENUM_HTF_BIAS bias = htfBias.Evaluate(endServer);

   PrintFormat("Bias Direction    : %s", (bias == BIAS_BULLISH ? "BULLISH (Longs only)" : (bias == BIAS_BEARISH ? "BEARISH (Shorts only)" : "NONE / UNCLEAR (No trade)")));
   PrintFormat("Deciding Timeframe: %s", (htfBias.GetDecidingTimeframe() == PERIOD_H2 ? "H2" : (htfBias.GetDecidingTimeframe() == PERIOD_H1 ? "H1" : "None")));
   PrintFormat("Reasoning         : %s", htfBias.GetReason());

   if(bias == BIAS_NONE)
   {
      Print("\n[RESULT] No trade for this date due to unclear HTF bias.");
      return;
   }

   // 3. Major 1H Swing Leg & Fib Pocket
   PrintFormat("\n--- [M5 FIB POCKET & MAJOR 1H SWING] ---");
   CFibPocket fibPocket;
   fibPocket.Init(InpHistoricalSymbol);
   HTFFibLeg leg;
   bool legFound = fibPocket.FindMajor1HSwingLeg(endServer, bias, leg);

   if(!legFound || !leg.isValid)
   {
      Print("Status: No qualifying major 1H swing leg found (5 candles/side, >= 2x ATR14)");
      return;
   }

   PrintFormat("Major 1H Swing Leg : %s to %s", TimeToString(leg.isBullishLeg ? leg.lowTime : leg.highTime, TIME_DATE|TIME_MINUTES),
                                                TimeToString(leg.isBullishLeg ? leg.highTime : leg.lowTime, TIME_DATE|TIME_MINUTES));
   PrintFormat("Swing Low / High   : %.5f / %.5f", leg.swingLow, leg.swingHigh);
   PrintFormat("Fib 61.8%% Level    : %.5f", leg.fib618);
   PrintFormat("Fib 70.0%% Midline  : %.5f", leg.fib700);
   PrintFormat("Fib 78.6%% Level    : %.5f", leg.fib786);
   PrintFormat("Fib Pocket Range   : %.5f to %.5f", leg.pocketBottom, leg.pocketTop);

   // 4. HTF Zones Mapping
   PrintFormat("\n--- [M5 HTF ZONES MAPPED IN FIB POCKET] ---");
   CHTF_Zones zones;
   zones.Init(InpHistoricalSymbol, cfg);
   int zoneCount = zones.MapZones(endServer, bias, asianHigh, asianLow, leg);
   PrintFormat("Total Qualifying Zones Found: %d", zoneCount);

   for(int i = 0; i < zoneCount; i++)
   {
      HTFZone z;
      if(zones.GetZone(i, z))
      {
         string typeStr = "";
         switch(z.type)
         {
            case ZONE_ORDER_BLOCK: typeStr = "Order Block"; break;
            case ZONE_FVG:         typeStr = "Fair Value Gap"; break;
            case ZONE_BPR:         typeStr = "Balanced Price Range"; break;
            case ZONE_BREAKER:     typeStr = "Breaker Block"; break;
            case ZONE_NESTED_FVG:  typeStr = "Nested FVG"; break;
            case ZONE_IFVG:        typeStr = "Inversion FVG"; break;
            default:               typeStr = "Unknown"; break;
         }

         PrintFormat("  Zone #%d: [%s][%s] Upper: %.5f | Lower: %.5f | Size: %.1f pts | Time: %s",
                     z.id, (z.timeframe == PERIOD_H1 ? "H1" : "15M"), typeStr,
                     z.upperPrice, z.lowerPrice, (z.upperPrice - z.lowerPrice) / cfg.pointSize,
                     TimeToString(z.barTime, TIME_DATE|TIME_MINUTES));
      }
   }

   Print("\n==================================================================");
   Print("                     END OF HISTORICAL AUDIT                      ");
   Print("==================================================================");
}
