//+------------------------------------------------------------------+
//|                                           TimeConversionTest.mq5 |
//|          Session-Based Multi-Asset Liquidity Sweep Strategy v2.1 |
//|                                  Copyright 2026, Quant Developer |
//+------------------------------------------------------------------+
#property copyright "Quant Developer"
#property link      ""
#property version   "1.00"

#include "..\Include\LiquiditySweep\Defines.mqh"
#include "..\Include\LiquiditySweep\Inputs.mqh"
#include "..\Include\LiquiditySweep\TimeManager.mqh"

int g_fileHandle = INVALID_HANDLE;

void OutLine(string s)
{
   Print(s);
   if(g_fileHandle != INVALID_HANDLE)
      FileWriteString(g_fileHandle, s + "\r\n");
}

//+------------------------------------------------------------------+
//| Script program start function                                    |
//+------------------------------------------------------------------+
void OnStart()
{
   g_fileHandle = FileOpen("TimeConversionTest_output.txt", FILE_WRITE|FILE_TXT|FILE_ANSI);

   OutLine("==================================================================");
   OutLine("       TIME CONVERSION VALIDATION TEST (NEW YORK vs SERVER)       ");
   OutLine("==================================================================");
   OutLine(StringFormat("Configured InpServerMinusNY_Hours: %d hours (Constant for NY Close brokers)", InpServerMinusNY_Hours));

   CTimeManager tm;

   //--- Test Case 1: Winter Date (January 15)
   MqlDateTime winterDt;
   winterDt.year = 2026; winterDt.mon = 1; winterDt.day = 15;
   winterDt.hour = 12; winterDt.min = 0; winterDt.sec = 0;
   datetime winterServer = StructToTime(winterDt);
   datetime winterNY     = tm.ServerToNY(winterServer);
   datetime backToWinterServer = tm.NYToServer(winterNY);

   // Estimated GMT for winter assuming GMT+2 broker in winter
   datetime winterGMT    = winterServer - 2 * 3600;
   bool winterDst        = tm.IsUSDST(winterGMT);
   datetime winterNYfromGmt = tm.GetNYTimeFromGMT(winterGMT);

   OutLine("\n[WINTER TEST] Date: 2026.01.15");
   OutLine(StringFormat("  Server Time               : %s", TimeToString(winterServer, TIME_DATE|TIME_SECONDS)));
   OutLine(StringFormat("  NY Time (Server - 7h)     : %s", TimeToString(winterNY, TIME_DATE|TIME_SECONDS)));
   OutLine(StringFormat("  Roundtrip to Server       : %s (Verified: %s)", 
               TimeToString(backToWinterServer, TIME_DATE|TIME_SECONDS),
               (winterServer == backToWinterServer ? "PASS" : "FAIL")));
   OutLine(StringFormat("  US DST Active (from GMT)  : %s (EST UTC-5)", (winterDst ? "YES" : "NO")));
   OutLine(StringFormat("  NY Time (from TimeGMT)    : %s (Verified vs Offset: %s)", 
               TimeToString(winterNYfromGmt, TIME_DATE|TIME_SECONDS),
               (winterNY == winterNYfromGmt ? "PASS (EXACT MATCH)" : "DIFFER")));

   datetime wAsianStart, wAsianEnd, wMidnight;
   tm.GetAsianRangeWindow(winterServer, wAsianStart, wAsianEnd, wMidnight);
   datetime wKzStart, wKzEnd;
   tm.GetKillZoneWindow(winterServer, wKzStart, wKzEnd);

   OutLine("  Asian Range Window (NY)   : 20:00 - 00:00");
   OutLine(StringFormat("  Asian Range Server Times  : %s to %s", 
               TimeToString(wAsianStart, TIME_DATE|TIME_MINUTES), 
               TimeToString(wAsianEnd, TIME_DATE|TIME_MINUTES)));
   OutLine(StringFormat("  Kill Zone Server Times    : %s to %s", 
               TimeToString(wKzStart, TIME_DATE|TIME_MINUTES), 
               TimeToString(wKzEnd, TIME_DATE|TIME_MINUTES)));

   //--- Test Case 2: Summer Date (July 15)
   MqlDateTime summerDt;
   summerDt.year = 2026; summerDt.mon = 7; summerDt.day = 15;
   summerDt.hour = 12; summerDt.min = 0; summerDt.sec = 0;
   datetime summerServer = StructToTime(summerDt);
   datetime summerNY     = tm.ServerToNY(summerServer);
   datetime backToSummerServer = tm.NYToServer(summerNY);

   // Estimated GMT for summer assuming GMT+3 broker in summer
   datetime summerGMT    = summerServer - 3 * 3600;
   bool summerDst        = tm.IsUSDST(summerGMT);
   datetime summerNYfromGmt = tm.GetNYTimeFromGMT(summerGMT);

   OutLine("\n[SUMMER TEST] Date: 2026.07.15");
   OutLine(StringFormat("  Server Time               : %s", TimeToString(summerServer, TIME_DATE|TIME_SECONDS)));
   OutLine(StringFormat("  NY Time (Server - 7h)     : %s", TimeToString(summerNY, TIME_DATE|TIME_SECONDS)));
   OutLine(StringFormat("  Roundtrip to Server       : %s (Verified: %s)", 
               TimeToString(backToSummerServer, TIME_DATE|TIME_SECONDS),
               (summerServer == backToSummerServer ? "PASS" : "FAIL")));
   OutLine(StringFormat("  US DST Active (from GMT)  : %s (EDT UTC-4)", (summerDst ? "YES" : "NO")));
   OutLine(StringFormat("  NY Time (from TimeGMT)    : %s (Verified vs Offset: %s)", 
               TimeToString(summerNYfromGmt, TIME_DATE|TIME_SECONDS),
               (summerNY == summerNYfromGmt ? "PASS (EXACT MATCH)" : "DIFFER")));

   datetime sAsianStart, sAsianEnd, sMidnight;
   tm.GetAsianRangeWindow(summerServer, sAsianStart, sAsianEnd, sMidnight);
   datetime sKzStart, sKzEnd;
   tm.GetKillZoneWindow(summerServer, sKzStart, sKzEnd);

   OutLine("  Asian Range Window (NY)   : 20:00 - 00:00");
   OutLine(StringFormat("  Asian Range Server Times  : %s to %s", 
               TimeToString(sAsianStart, TIME_DATE|TIME_MINUTES), 
               TimeToString(sAsianEnd, TIME_DATE|TIME_MINUTES)));
   OutLine(StringFormat("  Kill Zone Server Times    : %s to %s", 
               TimeToString(sKzStart, TIME_DATE|TIME_MINUTES), 
               TimeToString(sKzEnd, TIME_DATE|TIME_MINUTES)));

   //--- Test Case 3: Live Startup Sync Check
   datetime liveSrv = TimeCurrent();
   datetime liveGmt = TimeGMT();
   string syncWarning = "";
   OutLine("\n[LIVE TIME SYNC CHECK]");
   if(liveSrv > 0 && liveGmt > 0)
   {
      bool syncOk = tm.PerformTimeSyncCheck(liveSrv, liveGmt, syncWarning);
      if(syncOk)
         OutLine(StringFormat("  Result: PASS. Live Server (%s) and GMT (%s) match NY time with offset %d hrs.",
                     TimeToString(liveSrv, TIME_SECONDS), TimeToString(liveGmt, TIME_SECONDS), InpServerMinusNY_Hours));
      else
         OutLine(StringFormat("  Result: WARNING!\n%s", syncWarning));
   }
   else
   {
      OutLine("  Note: Live tick time not available in offline script mode.");
   }

   OutLine("\n==================================================================");
   OutLine("                    END OF CONVERSION TEST                        ");
   OutLine("==================================================================");

   if(g_fileHandle != INVALID_HANDLE)
   {
      FileClose(g_fileHandle);
      g_fileHandle = INVALID_HANDLE;
   }
}
