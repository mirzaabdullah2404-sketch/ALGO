//+------------------------------------------------------------------+
//|                                                   AsianRange.mqh |
//|          Session-Based Multi-Asset Liquidity Sweep Strategy v2.1 |
//|                                  Copyright 2026, Quant Developer |
//+------------------------------------------------------------------+
#property copyright "Quant Developer"
#property link      ""
#property strict

#include "Defines.mqh"
#include "Inputs.mqh"
#include "TimeManager.mqh"
#include "SymbolTable.mqh"

//+------------------------------------------------------------------+
//| Asian Range Manager Class                                        |
//+------------------------------------------------------------------+
class CAsianRange
{
private:
   string          m_symbol;
   SymbolConfig    m_cfg;
   AsianRangeData  m_data;
   CTimeManager   *m_timeMgr;

   int             m_skippedBarsCount;

public:
   CAsianRange() : m_symbol(""), m_timeMgr(NULL), m_skippedBarsCount(0)
   {
      Reset();
   }

   void Init(string symbol, const SymbolConfig &cfg, CTimeManager *timeMgr)
   {
      m_symbol  = symbol;
      m_cfg     = cfg;
      m_timeMgr = timeMgr;
      m_skippedBarsCount = 0;
      Reset();
   }

   void Reset()
   {
      m_data.startTimeNY     = 0;
      m_data.endTimeNY       = 0;
      m_data.startTimeServer = 0;
      m_data.endTimeServer   = 0;
      m_data.high            = 0.0;
      m_data.low             = 0.0;
      m_data.rangePoints     = 0.0;
      m_data.rangePips       = 0.0;
      m_data.isForming       = false;
      m_data.isLocked        = false;
      m_data.isValid         = false;
      m_data.skipReason      = "";
   }

   const AsianRangeData GetData() const { return m_data; }
   bool  IsLocked() const { return m_data.isLocked; }
   bool  IsValid() const  { return m_data.isValid; }
   double High() const    { return m_data.high; }
   double Low() const     { return m_data.low; }

   //--- Update Asian Range based on current server time
   bool Update(datetime currentServerTime)
   {
      if(m_timeMgr == NULL || m_symbol == "")
         return false;

      datetime startServer, endServer, cycleMidnightNY;
      m_timeMgr.GetAsianRangeWindow(currentServerTime, startServer, endServer, cycleMidnightNY);

      // If we crossed into a new trading cycle, reset range
      if(m_data.endTimeServer != 0 && endServer != m_data.endTimeServer)
      {
         Reset();
      }

      m_data.startTimeServer = startServer;
      m_data.endTimeServer   = endServer;
      m_data.startTimeNY     = m_timeMgr.ServerToNY(startServer);
      m_data.endTimeNY       = m_timeMgr.ServerToNY(endServer);

      // If current time is before Asian session start, do nothing
      if(currentServerTime < startServer)
      {
         m_data.isForming = false;
         m_data.isLocked  = false;
         return false;
      }

      // If current time is within Asian session (20:00 - 00:00 NY), track real-time forming range
      if(currentServerTime >= startServer && currentServerTime < endServer)
      {
         m_data.isForming = true;
         m_data.isLocked  = false;
         ComputeRangeFromBars(startServer, currentServerTime);
         return true;
      }

      // If current time >= endServer (00:00 NY onwards), range must be locked
      if(currentServerTime >= endServer)
      {
         if(!m_data.isLocked)
         {
            LockRange(startServer, endServer);
         }
         return true;
      }

      return false;
   }

private:
   //--- Compute intermediate high and low from 15M wicks
   void ComputeRangeFromBars(datetime fromServer, datetime toServer)
   {
      MqlRates rates[];
      ArraySetAsSeries(rates, false); // Oldest first
      // Asian window is [20:00 NY, 00:00 NY). Since MT5 CopyRates stop time is inclusive,
      // query up to toServer - 1 (23:59:59 NY / 06:59:59 Server) to omit the 17th bar opening at 07:00:00.
      datetime queryEnd = (toServer > fromServer ? toServer - 1 : toServer);
      int count = CopyRates(m_symbol, PERIOD_M15, fromServer, queryEnd, rates);
      if(count <= 0)
         return;

      double highestWick = rates[0].high;
      double lowestWick  = rates[0].low;

      for(int i = 1; i < count; i++)
      {
         if(rates[i].high > highestWick)
            highestWick = rates[i].high;
         if(rates[i].low < lowestWick)
            lowestWick = rates[i].low;
      }

      m_data.high = highestWick;
      m_data.low  = lowestWick;
      m_data.rangePoints = (highestWick - lowestWick);
      if(m_cfg.pointSize > 0.0)
         m_data.rangePips = (m_cfg.pipSize > 0.0 ? m_data.rangePoints / (m_cfg.pipSize / m_cfg.pointSize) : 0.0);
   }

   //--- Lock range at 00:00 NY and validate against symbol specifications
   void LockRange(datetime fromServer, datetime toServer)
   {
      MqlRates rates[];
      ArraySetAsSeries(rates, false);
      // Query window [fromServer, toServer - 1] to omit the 17th bar opening at 07:00:00 server
      datetime queryEnd = (toServer > fromServer ? toServer - 1 : toServer);
      int count = CopyRates(m_symbol, PERIOD_M15, fromServer, queryEnd, rates);

      // Verify market was open for the window (M1 rule: exactly 16 bars for full session)
      int requiredBars = (InpRequireFullAsianBars ? 16 : 12);
      if(count < requiredBars)
      {
         m_data.isLocked   = true;
         m_data.isValid    = false;
         m_data.skipReason = StringFormat("Market not open for whole Asian window (bars %d < %d)", count, requiredBars);
         return;
      }

      double highestWick = rates[0].high;
      double lowestWick  = rates[0].low;

      for(int i = 1; i < count; i++)
      {
         if(rates[i].high > highestWick)
            highestWick = rates[i].high;
         if(rates[i].low < lowestWick)
            lowestWick = rates[i].low;
      }

      m_data.high = highestWick;
      m_data.low  = lowestWick;
      m_data.rangePoints = (highestWick - lowestWick);
      
      double rangeInPoints = m_data.rangePoints / m_cfg.pointSize;
      if(m_cfg.pipSize > 0.0)
         m_data.rangePips = m_data.rangePoints / (m_cfg.pipSize);

      m_data.isForming = false;
      m_data.isLocked  = true;

      // Validate range size against per-symbol constraints (M3 rule)
      if(InpFilterAsianRange)
      {
         if(rangeInPoints < m_cfg.minAsianRangePoints)
         {
            m_data.isValid    = false;
            m_data.skipReason = StringFormat("Asian range too small: %.1f pts (Min: %.1f pts)", 
                                             rangeInPoints, m_cfg.minAsianRangePoints);
            return;
         }

         if(rangeInPoints > m_cfg.maxAsianRangePoints)
         {
            m_data.isValid    = false;
            m_data.skipReason = StringFormat("Asian range too large: %.1f pts (Max: %.1f pts)", 
                                             rangeInPoints, m_cfg.maxAsianRangePoints);
            return;
         }
      }

      m_data.isValid    = true;
      m_data.skipReason = "VALID";
   }
};
