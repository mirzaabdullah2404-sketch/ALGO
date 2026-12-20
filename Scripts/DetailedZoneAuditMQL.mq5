//+------------------------------------------------------------------+
//|                                        DetailedZoneAuditMQL.mq5  |
//|          Session-Based Multi-Asset Liquidity Sweep Strategy v2.2 |
//|                                  Copyright 2026, Quant Developer |
//+------------------------------------------------------------------+
#property copyright "Quant Developer"
#property link      ""
#property version   "2.20"
#property strict

#include "..\Include\LiquiditySweep\Defines.mqh"
#include "..\Include\LiquiditySweep\Inputs.mqh"
#include "..\Include\LiquiditySweep\SymbolTable.mqh"
#include "..\Include\LiquiditySweep\TimeManager.mqh"
#include "..\Include\LiquiditySweep\AsianRange.mqh"
#include "..\Include\LiquiditySweep\HTFBias.mqh"
#include "..\Include\LiquiditySweep\FibPocket.mqh"
#include "..\Include\LiquiditySweep\HTFZones.mqh"

//+------------------------------------------------------------------+
//| Helper to log to both file and console                           |
//+------------------------------------------------------------------+
int g_fileHandle = INVALID_HANDLE;
void LogMsg(string msg)
{
   Print(msg);
   if(g_fileHandle != INVALID_HANDLE)
      FileWriteString(g_fileHandle, msg + "\r\n");
}

//+------------------------------------------------------------------+
//| Script program start function                                    |
//+------------------------------------------------------------------+
void OnStart()
{
   string fileName = "LiquiditySweep\\Audit_Report_Spec22.txt";
   FolderCreate("LiquiditySweep");
   g_fileHandle = FileOpen(fileName, FILE_WRITE|FILE_TXT|FILE_ANSI);

   LogMsg("==============================================================================================================");
   LogMsg("            MQL5 ZONE AUDIT REPORT (SPEC v2.2: 2H & 1H ZONES ONLY)            ");
   LogMsg("==============================================================================================================");

   CSymbolTable symbolTable;
   if(!symbolTable.Initialize("EURUSD,GBPUSD,USDJPY,AUDUSD,XAUUSD,US30,NAS100", "NAS100=USTEC,SPX500=US500,GER40=DE40,USOIL=WTI,UKOIL=BRN,XNGUSD=NG"))
   {
      LogMsg("[ERROR] Failed to initialize Symbol Table.");
      if(g_fileHandle != INVALID_HANDLE) FileClose(g_fileHandle);
      return;
   }

   CTimeManager timeMgr;

   //=========================================================================
   // PART 1: DETAILED 3-DATE AUDIT FOR EURUSD (2H & 1H ZONES BEFORE FIB)
   //=========================================================================
   datetime testDates[3] = {
      D'2026.01.14 07:00', // Date 1: Winter
      D'2026.03.18 07:00', // Date 2: March DST Window
      D'2026.10.29 07:00'  // Date 3: October DST Window
   };
   string dateLabels[3] = {
      "DATE 1: 2026.01.14 (Winter, Wednesday)",
      "DATE 2: 2026.03.18 (March DST Gap, Wednesday)",
      "DATE 3: 2026.10.29 (October DST Gap, Thursday)"
   };

   SymbolConfig cfgEUR;
   symbolTable.GetConfig("EURUSD", cfgEUR);

   for(int d = 0; d < 3; d++)
   {
      datetime evalTime = testDates[d];
      LogMsg("\n--------------------------------------------------------------------------------------------------------------");
      LogMsg(StringFormat(">>> %s <<<", dateLabels[d]));
      LogMsg("--------------------------------------------------------------------------------------------------------------");

      // 1. Asian Range
      datetime startSrv, endSrv, nyMid;
      timeMgr.GetAsianRangeWindow(evalTime, startSrv, endSrv, nyMid);

      MqlRates m15Rates[];
      ArraySetAsSeries(m15Rates, false);
      int m15Count = CopyRates("EURUSD", PERIOD_M15, startSrv, endSrv, m15Rates);
      double asianHigh = 0.0, asianLow = 0.0;
      if(m15Count > 0)
      {
         asianHigh = m15Rates[0].high;
         asianLow  = m15Rates[0].low;
         for(int i = 1; i < m15Count; i++)
         {
            if(m15Rates[i].high > asianHigh) asianHigh = m15Rates[i].high;
            if(m15Rates[i].low < asianLow)   asianLow  = m15Rates[i].low;
         }
      }
      double arPips = (cfgEUR.pipSize > 0 ? (asianHigh - asianLow) / cfgEUR.pipSize : 0);
      LogMsg(StringFormat("Asian Window (NY)     : %s to %s", TimeToString(timeMgr.ServerToNY(startSrv), TIME_MINUTES), TimeToString(timeMgr.ServerToNY(endSrv), TIME_MINUTES)));
      LogMsg(StringFormat("Asian Window (Server) : %s to %s (Bars: %d/16)", TimeToString(startSrv, TIME_DATE|TIME_MINUTES), TimeToString(endSrv, TIME_DATE|TIME_MINUTES), m15Count));
      LogMsg(StringFormat("Asian High / Low      : %.5f / %.5f (Range: %.1f pips)", asianHigh, asianLow, arPips));

      // 2. HTF Bias
      CHTF_Bias biasModule;
      biasModule.Init("EURUSD");
      ENUM_HTF_BIAS bias = biasModule.Evaluate(evalTime);
      string biasStr = (bias == BIAS_BULLISH ? "BULLISH (Longs only)" : (bias == BIAS_BEARISH ? "BEARISH (Shorts only)" : "NONE / UNCLEAR (No trade)"));
      LogMsg(StringFormat("HTF Bias Direction    : %s (Deciding TF: %s)", biasStr, (biasModule.GetDecidingTimeframe() == PERIOD_H2 ? "2H" : "1H")));
      LogMsg(StringFormat("HTF Bias Reasoning    : %s", biasModule.GetReason()));

      // 3. Fib Pocket
      CFibPocket fibModule;
      fibModule.Init("EURUSD");
      HTFFibLeg leg;
      bool hasLeg = fibModule.FindMajor1HSwingLeg(evalTime, bias, leg);
      if(hasLeg && leg.isValid)
      {
         LogMsg(StringFormat("Major 1H Swing Leg    : %.5f (%s) -> %.5f (%s)",
                             leg.swingLow, TimeToString(leg.lowTime, TIME_DATE|TIME_MINUTES),
                             leg.swingHigh, TimeToString(leg.highTime, TIME_DATE|TIME_MINUTES)));
         LogMsg(StringFormat("Fib Pocket Levels     : 61.8%%=%.5f | 70.0%%=%.5f | 78.6%%=%.5f [Pocket: %.5f - %.5f]",
                             leg.fib618, leg.fib700, leg.fib786, leg.pocketBottom, leg.pocketTop));
      }
      else
      {
         LogMsg("Major 1H Swing Leg    : NONE (No qualifying swing leg found)");
      }

      // 4. Raw Zones Audit (2H and 1H)
      CHTF_Zones zoneModule;
      zoneModule.Init("EURUSD", cfgEUR);
      RawZoneAuditRecord auditRecords[];
      int totalRaw = zoneModule.AuditRawZones(evalTime, bias, asianHigh, asianLow, leg, auditRecords);

      int count2H = 0, count1H = 0;
      for(int i = 0; i < totalRaw; i++)
      {
         if(auditRecords[i].timeframe == PERIOD_H2) count2H++;
         else if(auditRecords[i].timeframe == PERIOD_H1) count1H++;
      }

      LogMsg(StringFormat("\nRAW ZONES DETECTED BEFORE FIB FILTER (Total: %d | 2H: %d | 1H: %d):", totalRaw, count2H, count1H));
      LogMsg(StringFormat("%-3s | %-12s | %-3s | %-16s | %-21s | %-6s | %-6s | %s",
                          "#", "Type", "TF", "Bar Time", "Price Range", "Pips", "Fresh?", "Rejection Reason"));
      LogMsg("--------------------------------------------------------------------------------------------------------------");

      for(int i = 0; i < totalRaw; i++)
      {
         string tfStr = (auditRecords[i].timeframe == PERIOD_H2 ? "2H" : "1H");
         string prStr = StringFormat("%.5f - %.5f", auditRecords[i].lowerPrice, auditRecords[i].upperPrice);
         string frStr = (auditRecords[i].isMitigated ? "No" : "Yes");
         LogMsg(StringFormat("%-3d | %-12s | %-3s | %-16s | %-21s | %-6.1f | %-6s | %s",
                             auditRecords[i].id, ZoneTypeToString(auditRecords[i].type), tfStr,
                             TimeToString(auditRecords[i].barTime, TIME_DATE|TIME_MINUTES),
                             prStr, auditRecords[i].sizePips, frStr, auditRecords[i].rejectionReason));
      }
   }

   //=========================================================================
   // PART 2: 3-MONTH MULTI-SYMBOL MATRIX SCAN (9 COMBINATIONS x 5 SYMBOLS)
   //=========================================================================
   LogMsg("\n==============================================================================================================");
   LogMsg("         PART 2: 3-MONTH SETUP COUNT MATRIX (AUG 10, 2026 - NOV 06, 2026)         ");
   LogMsg("==============================================================================================================");

   string symbols[5] = {"EURUSD", "GBPUSD", "USDJPY", "AUDUSD", "XAUUSD"};
   ENUM_FIB_TIMEFRAME fibTfs[3] = {FIB_TF_H1, FIB_TF_H4, FIB_TF_D1};
   string fibTfNames[3] = {"1H Leg", "4H Leg", "Daily Leg"};

   ENUM_FIB_FILTER_MODE filterModes[3] = {FIB_FILTER_ENTIRE_INSIDE, FIB_FILTER_PROXIMAL_IN_POCKET, FIB_FILTER_OVERLAP};
   string modeNames[3] = {"Strict (Inside)", "Proximal in Pocket", "Overlap"};

   // Matrix counts: [symbol][fibTf][mode]
   int setupMatrix[5][3][3];
   ArrayInitialize(setupMatrix, 0);

   int skippedBarsCount[5];
   ArrayInitialize(skippedBarsCount, 0);

   int totalTradingDays[5];
   ArrayInitialize(totalTradingDays, 0);

   // Scan last 65 trading days (approx 3 months: Aug 10, 2026 to Nov 06, 2026)
   datetime scanStart = D'2026.08.10 07:00';
   datetime scanEnd   = D'2026.11.06 07:00';

   for(int s = 0; s < 5; s++)
   {
      string sym = symbols[s];
      SymbolConfig symCfg;
      symbolTable.GetConfig(sym, symCfg);

      CHTF_Bias sBiasModule;
      sBiasModule.Init(sym);

      CFibPocket sFibModule;
      sFibModule.Init(sym);

      CHTF_Zones sZonesModule;
      sZonesModule.Init(sym, symCfg);

      for(datetime dTime = scanStart; dTime <= scanEnd; dTime += 86400)
      {
         // Skip weekends
         MqlDateTime dt;
         TimeToStruct(dTime, dt);
         if(dt.day_of_week == 0 || dt.day_of_week == 6)
            continue;

         totalTradingDays[s]++;

         // Asian range bar check (16/16 rule)
         datetime srvStart, srvEnd, nyCycleMid;
         timeMgr.GetAsianRangeWindow(dTime, srvStart, srvEnd, nyCycleMid);

         MqlRates arRates[];
         ArraySetAsSeries(arRates, false);
         int barsCount = CopyRates(sym, PERIOD_M15, srvStart, srvEnd, arRates);
         if(barsCount < 16)
         {
            skippedBarsCount[s]++;
            continue; // Skip this day
         }

         double aHigh = arRates[0].high;
         double aLow  = arRates[0].low;
         for(int b = 1; b < barsCount; b++)
         {
            if(arRates[b].high > aHigh) aHigh = arRates[b].high;
            if(arRates[b].low < aLow)   aLow  = arRates[b].low;
         }

         // Evaluate HTF bias
         ENUM_HTF_BIAS dayBias = sBiasModule.Evaluate(dTime);
         if(dayBias == BIAS_NONE)
            continue;

         // Test each combination of Fib Leg TF and Filter Mode
         for(int ft = 0; ft < 3; ft++)
         {
            sFibModule.SetFibTimeframe(fibTfs[ft]);

            HTFFibLeg sLeg;
            if(!sFibModule.FindMajor1HSwingLeg(dTime, dayBias, sLeg) || !sLeg.isValid)
               continue;

            for(int fm = 0; fm < 3; fm++)
            {
               sZonesModule.SetFibFilterMode(filterModes[fm]);

               int validZones = sZonesModule.MapZones(dTime, dayBias, aHigh, aLow, sLeg);
               if(validZones > 0)
               {
                  setupMatrix[s][ft][fm]++;
               }
            }
         }
      }
   }

   //=========================================================================
   // PART 3: OUTPUT 3-MONTH MATRIX RESULTS
   //=========================================================================
   LogMsg("\n--- 16/16 ASIAN BAR RULE SKIPPED DAYS SUMMARY ---");
   for(int s = 0; s < 5; s++)
   {
      LogMsg(StringFormat("%-8s : %2d days skipped out of %d trading days (%.1f%% coverage)",
                          symbols[s], skippedBarsCount[s], totalTradingDays[s],
                          (100.0 * (totalTradingDays[s] - skippedBarsCount[s])) / (totalTradingDays[s] > 0 ? totalTradingDays[s] : 1)));
   }

   LogMsg("\n--- QUALIFYING SETUP COUNTS OVER LAST 3 MONTHS (2H & 1H ZONES) ---");
   LogMsg(StringFormat("%-8s | %-10s | %-18s | %-20s | %-12s",
                       "Symbol", "Fib Leg TF", "Strict (Inside)", "Proximal in Pocket", "Overlap"));
   LogMsg("-----------------------------------------------------------------------------------------");

   int colTotals[3][3];
   ArrayInitialize(colTotals, 0);

   for(int s = 0; s < 5; s++)
   {
      for(int ft = 0; ft < 3; ft++)
      {
         LogMsg(StringFormat("%-8s | %-10s | %18d | %20d | %12d",
                             symbols[s], fibTfNames[ft],
                             setupMatrix[s][ft][0], setupMatrix[s][ft][1], setupMatrix[s][ft][2]));
         for(int fm = 0; fm < 3; fm++)
            colTotals[ft][fm] += setupMatrix[s][ft][fm];
      }
      LogMsg("-----------------------------------------------------------------------------------------");
   }

   LogMsg(">>> OVERALL TOTALS (ALL 5 SYMBOLS COMBINED) <<<");
   for(int ft = 0; ft < 3; ft++)
   {
      LogMsg(StringFormat("%-8s | %-10s | %18d | %20d | %12d",
                          "TOTAL", fibTfNames[ft],
                          colTotals[ft][0], colTotals[ft][1], colTotals[ft][2]));
   }
   LogMsg("=========================================================================================");

   if(g_fileHandle != INVALID_HANDLE)
   {
      FileClose(g_fileHandle);
      LogMsg(StringFormat("\n[SUCCESS] Full audit report saved to: MQL5\\Files\\%s", fileName));
   }
}
//+------------------------------------------------------------------+
