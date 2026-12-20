//+------------------------------------------------------------------+
//|                                                  TimeManager.mqh |
//|          Session-Based Multi-Asset Liquidity Sweep Strategy v2.1 |
//|                                  Copyright 2026, Quant Developer |
//+------------------------------------------------------------------+
#property copyright "Quant Developer"
#property link      ""
#property strict

#include "Defines.mqh"
#include "Inputs.mqh"

//+------------------------------------------------------------------+
//| Session Phase Enum                                               |
//+------------------------------------------------------------------+
enum ENUM_SESSION_PHASE
{
   PHASE_ASIAN_FORMING,    // 20:00 - 00:00 NY
   PHASE_PRE_KILLZONE,     // 00:00 - 02:00 NY (Range locked, bias & zones set)
   PHASE_KILLZONE_ACTIVE,  // 02:00 - 17:00 NY (Active monitoring & entries)
   PHASE_POST_KILLZONE,    // 17:00 - 20:00 NY (Unfilled cancelled, trades managed)
   PHASE_OUTSIDE_HOURS     // Outside normal operating hours (e.g. weekend)
};

//+------------------------------------------------------------------+
//| Time & Session Management Class                                  |
//+------------------------------------------------------------------+
class CTimeManager
{
private:
   int m_serverMinusNY_Seconds;

public:
   CTimeManager()
   {
      m_serverMinusNY_Seconds = InpServerMinusNY_Hours * 3600;
   }

   //--- Convert Server Time to New York Time
   datetime ServerToNY(datetime serverTime) const
   {
      return (serverTime - m_serverMinusNY_Seconds);
   }

   //--- Convert New York Time to Server Time
   datetime NYToServer(datetime nyTime) const
   {
      return (nyTime + m_serverMinusNY_Seconds);
   }

   //--- Decompose a datetime into MqlDateTime
   void TimeToStructSafe(datetime t, MqlDateTime &dt) const
   {
      TimeToStruct(t, dt);
   }

   //--- US Daylight Saving Time (DST) calculation from GMT
   // US Rule: Starts 2nd Sunday of March (02:00 EST -> 07:00 GMT)
   //          Ends 1st Sunday of November (02:00 EDT -> 06:00 GMT)
   bool IsUSDST(datetime gmtTime) const
   {
      MqlDateTime dt;
      TimeToStruct(gmtTime, dt);

      // Months before March (Jan, Feb) -> Standard Time (EST = UTC-5)
      if(dt.mon < 3 || dt.mon > 11)
         return false;

      // Months between April and October -> Daylight Saving Time (EDT = UTC-4)
      if(dt.mon > 3 && dt.mon < 11)
         return true;

      // March: Starts on the 2nd Sunday at 07:00 GMT
      if(dt.mon == 3)
      {
         // Find day of 1st Sunday of March
         MqlDateTime m1;
         m1.year = dt.year; m1.mon = 3; m1.day = 1; m1.hour = 0; m1.min = 0; m1.sec = 0;
         datetime t1 = StructToTime(m1);
         MqlDateTime dt1;
         TimeToStruct(t1, dt1);
         int firstSunday = 1 + ((7 - dt1.day_of_week) % 7);
         int secondSunday = firstSunday + 7;

         if(dt.day < secondSunday)
            return false;
         if(dt.day > secondSunday)
            return true;
         return (dt.hour >= 7);
      }

      // November: Ends on the 1st Sunday at 06:00 GMT
      if(dt.mon == 11)
      {
         MqlDateTime n1;
         n1.year = dt.year; n1.mon = 11; n1.day = 1; n1.hour = 0; n1.min = 0; n1.sec = 0;
         datetime t1 = StructToTime(n1);
         MqlDateTime dt1;
         TimeToStruct(t1, dt1);
         int firstSunday = 1 + ((7 - dt1.day_of_week) % 7);

         if(dt.day < firstSunday)
            return true;
         if(dt.day > firstSunday)
            return false;
         return (dt.hour < 6);
      }

      return false;
   }

   //--- Compute New York Time from TimeGMT() using US DST rules
   datetime GetNYTimeFromGMT(datetime gmtTime) const
   {
      bool isDst = IsUSDST(gmtTime);
      int nyOffsetHours = (isDst ? -4 : -5); // EDT is UTC-4, EST is UTC-5
      return (gmtTime + nyOffsetHours * 3600);
   }

   //--- Real Startup Check: Compare NY from TimeGMT() with ServerTime - Offset
   bool PerformTimeSyncCheck(datetime serverTime, datetime gmtTime, string &warningMsg) const
   {
      warningMsg = "";
      if(gmtTime <= 0 || serverTime <= 0)
         return true;

      datetime nyFromOffset = ServerToNY(serverTime);
      datetime nyFromGMT    = GetNYTimeFromGMT(gmtTime);

      long diffSec = (long)MathAbs((double)(nyFromOffset - nyFromGMT));
      if(diffSec > 300) // Discrepancy > 5 minutes
      {
         warningMsg = StringFormat(
            "*** CRITICAL TIME MISMATCH WARNING ***\n"
            "Calculated NY Time from TimeGMT() [US DST rules]       : %s\n"
            "Calculated NY Time from ServerTime minus %d hrs offset  : %s\n"
            "Discrepancy: %d seconds (%d minutes).\n"
            "Please check broker server clock or InpServerMinusNY_Hours setting!",
            TimeToString(nyFromGMT, TIME_DATE|TIME_SECONDS),
            InpServerMinusNY_Hours,
            TimeToString(nyFromOffset, TIME_DATE|TIME_SECONDS),
            diffSec, diffSec / 60);
         return false;
      }
      return true;
   }

   //--- Determine the current active trading date (NY date)
   // A new trading cycle begins at 20:00 NY.
   datetime GetCurrentTradingCycleNYMidnight(datetime serverTime) const
   {
      datetime nyTime = ServerToNY(serverTime);
      MqlDateTime dt;
      TimeToStruct(nyTime, dt);

      // Construct midnight (00:00:00) of the current NY date
      dt.hour = 0;
      dt.min  = 0;
      dt.sec  = 0;
      datetime nyMidnight = StructToTime(dt);

      // If current NY time is >= 20:00, the cycle's midnight is TOMORROW 00:00 NY
      MqlDateTime curDt;
      TimeToStruct(nyTime, curDt);
      if(curDt.hour >= InpAsianStartNYHour)
      {
         nyMidnight += 86400; // Next day's midnight
      }

      return nyMidnight;
   }

   //--- Get the Asian Range window [StartServer, EndServer] for the current trading cycle
   void GetAsianRangeWindow(datetime serverTime, datetime &startServer, datetime &endServer, datetime &nyCycleMidnight) const
   {
      nyCycleMidnight = GetCurrentTradingCycleNYMidnight(serverTime);
      
      datetime asianStartNY = nyCycleMidnight - (24 - InpAsianStartNYHour) * 3600; // 20:00 NY
      datetime asianEndNY   = nyCycleMidnight;                                     // 00:00 NY

      startServer = NYToServer(asianStartNY);
      endServer   = NYToServer(asianEndNY);
   }

   //--- Get the Kill Zone window [StartServer, EndServer] for the current trading cycle
   void GetKillZoneWindow(datetime serverTime, datetime &kzStartServer, datetime &kzEndServer) const
   {
      datetime nyCycleMidnight = GetCurrentTradingCycleNYMidnight(serverTime);
      datetime kzStartNY = nyCycleMidnight + InpKillZoneStartNYHour * 3600 + InpKillZoneStartNYMin * 60; // 02:00 NY
      datetime kzEndNY   = nyCycleMidnight + InpMonitoringEndNYHour * 3600 + InpMonitoringEndNYMin * 60;  // 17:00 NY

      kzStartServer = NYToServer(kzStartNY);
      kzEndServer   = NYToServer(kzEndNY);
   }

   //--- Determine Current Session Phase
   ENUM_SESSION_PHASE GetCurrentSessionPhase(datetime serverTime) const
   {
      datetime nyTime = ServerToNY(serverTime);
      MqlDateTime dt;
      TimeToStruct(nyTime, dt);

      // Weekend check (Saturday 00:00 NY to Sunday 17:00 NY)
      if(dt.day_of_week == 6) // Saturday
         return PHASE_OUTSIDE_HOURS;
      if(dt.day_of_week == 0 && dt.hour < InpAsianStartNYHour) // Sunday before 20:00 NY
         return PHASE_OUTSIDE_HOURS;

      int currentMinuteOfDay = dt.hour * 60 + dt.min;
      int kzStartMin         = InpKillZoneStartNYHour * 60 + InpKillZoneStartNYMin; // 02:00 = 120
      int kzEndMin           = InpMonitoringEndNYHour * 60 + InpMonitoringEndNYMin; // 17:00 = 1020

      // 20:00 - 23:59 NY -> Asian Forming
      if(dt.hour >= InpAsianStartNYHour)
         return PHASE_ASIAN_FORMING;

      // 00:00 - 01:59 NY -> Pre-Killzone (Range locked at 00:00, bias and zones mapped)
      if(currentMinuteOfDay < kzStartMin)
         return PHASE_PRE_KILLZONE;

      // 02:00 - 16:59 NY -> Kill Zone Active
      if(currentMinuteOfDay < kzEndMin)
         return PHASE_KILLZONE_ACTIVE;

      // 17:00 - 19:59 NY -> Post-Killzone (cancel unfilled, manage running)
      return PHASE_POST_KILLZONE;
   }

   //--- Verify whether the market for a given symbol is open for the entire Asian window
   bool IsMarketOpenForWholeAsianWindow(string symbol, datetime startServer, datetime endServer) const
   {
      MqlRates rates[];
      ArraySetAsSeries(rates, false);
      int copied = CopyRates(symbol, PERIOD_M15, startServer, endServer, rates);
      if(copied < 12)
         return false;
      return true;
   }
};
