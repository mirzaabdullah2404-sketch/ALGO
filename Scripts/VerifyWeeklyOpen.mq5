//+------------------------------------------------------------------+
//|                                            VerifyWeeklyOpen.mq5  |
//|          Session-Based Multi-Asset Liquidity Sweep Strategy v2.1 |
//|                                  Copyright 2026, Quant Developer |
//+------------------------------------------------------------------+
#property copyright "Quant Developer"
#property link      ""
#property version   "1.00"

#include "..\Include\LiquiditySweep\Defines.mqh"
#include "..\Include\LiquiditySweep\Inputs.mqh"
#include "..\Include\LiquiditySweep\TimeManager.mqh"

void OnStart()
{
   Print("==================================================================");
   Print("       WEEKLY FIRST BAR (H1) OFFSET VERIFICATION (EURUSD 2026)    ");
   Print("==================================================================");

   CTimeManager tm;

   // Target test dates: 10 representative weeks in 2026 covering normal and DST gap periods
   // 1. Jan 11 (Winter)
   // 2. Feb 15 (Winter)
   // 3. Mar 01 (Pre-US DST)
   // 4. Mar 08 (US DST start week)
   // 5. Mar 15 (US DST active, EU DST not yet - March 8-28 window)
   // 6. Mar 22 (March 8-28 window)
   // 7. Jul 12 (Summer)
   // 8. Oct 18 (Pre-EU DST)
   // 9. Oct 25 (EU DST end week - Oct 25-31 window)
   // 10. Nov 01 (US DST end week)

   datetime testWeeks[10];
   testWeeks[0] = D'2026.01.11 00:00';
   testWeeks[1] = D'2026.02.15 00:00';
   testWeeks[2] = D'2026.03.01 00:00';
   testWeeks[3] = D'2026.03.08 00:00';
   testWeeks[4] = D'2026.03.15 00:00';
   testWeeks[5] = D'2026.03.22 00:00';
   testWeeks[6] = D'2026.07.12 00:00';
   testWeeks[7] = D'2026.10.18 00:00';
   testWeeks[8] = D'2026.10.25 00:00';
   testWeeks[9] = D'2026.11.01 00:00';

   string labels[10];
   labels[0] = "Winter Baseline";
   labels[1] = "Winter Baseline";
   labels[2] = "Pre-US DST";
   labels[3] = "March 8-28 Window (US DST Begins)";
   labels[4] = "March 8-28 Window (Transatlantic Gap)";
   labels[5] = "March 8-28 Window (Transatlantic Gap)";
   labels[6] = "Summer Baseline";
   labels[7] = "Pre-EU DST End";
   labels[8] = "Oct 25-31 Window (EU DST Ends)";
   labels[9] = "Nov 1 Window (US DST Ends)";

   PrintFormat("%-3s | %-37s | %-19s | %-19s | %s",
               "#", "Week Period / Description", "First H1 Bar (Server)", "Equivalent NY Time", "Status");
   Print("--------------------------------------------------------------------------------------------------");

   for(int w = 0; w < 10; w++)
   {
      datetime weekStart = testWeeks[w];
      datetime weekEnd   = weekStart + 7 * 86400;

      MqlRates rates[];
      ArraySetAsSeries(rates, false);
      int copied = CopyRates("EURUSD", PERIOD_H1, weekStart, weekEnd, rates);

      if(copied <= 0)
      {
         PrintFormat("%-3d | %-37s | %-19s | %-19s | NO DATA",
                     w + 1, labels[w], TimeToString(weekStart, TIME_DATE), "-");
         continue;
      }

      datetime firstBarServer = rates[0].time;
      datetime firstBarNY     = tm.ServerToNY(firstBarServer);

      MqlDateTime dtServer, dtNY;
      TimeToStruct(firstBarServer, dtServer);
      TimeToStruct(firstBarNY, dtNY);

      // Check if Monday 00:00 server time
      bool isMonday00 = (dtServer.day_of_week == 1 && dtServer.hour == 0 && dtServer.min == 0);
      bool isSunday17NY = (dtNY.day_of_week == 0 && dtNY.hour == 17 && dtNY.min == 0);

      string status = (isMonday00 && isSunday17NY ? "VERIFIED (Monday 00:00 = Sunday 17:00 NY)" :
                      (isMonday00 ? "VERIFIED (Monday 00:00 Server)" : "SHIFTED"));

      PrintFormat("%-2d  | %-37s | %-19s | %-19s | %s",
                  w + 1, labels[w],
                  TimeToString(firstBarServer, TIME_DATE|TIME_MINUTES),
                  TimeToString(firstBarNY, TIME_DATE|TIME_MINUTES),
                  status);
   }

   Print("==================================================================");
}
