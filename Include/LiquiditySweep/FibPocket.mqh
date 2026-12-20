//+------------------------------------------------------------------+
//|                                                    FibPocket.mqh |
//|          Session-Based Multi-Asset Liquidity Sweep Strategy v2.1 |
//|                                  Copyright 2026, Quant Developer |
//+------------------------------------------------------------------+
#property copyright "Quant Developer"
#property link      ""
#property strict

#include "Defines.mqh"
#include "Inputs.mqh"

//+------------------------------------------------------------------+
//| Fibonacci Pocket & Major Swing Manager                           |
//+------------------------------------------------------------------+
class CFibPocket
{
private:
   string                 m_symbol;
   int                    m_atrHandle;
   ENUM_HTF_FIB_LEG_TF    m_fibTfMode;

public:
   CFibPocket() : m_symbol(""), m_atrHandle(INVALID_HANDLE), m_fibTfMode(InpHTFFibLegTF) {}
   ~CFibPocket()
   {
      if(m_atrHandle != INVALID_HANDLE)
      {
         IndicatorRelease(m_atrHandle);
         m_atrHandle = INVALID_HANDLE;
      }
   }

   void SetFibTimeframe(ENUM_HTF_FIB_LEG_TF tfMode)
   {
      m_fibTfMode = tfMode;
      if(m_atrHandle != INVALID_HANDLE)
      {
         IndicatorRelease(m_atrHandle);
         m_atrHandle = INVALID_HANDLE;
      }
   }

   ENUM_TIMEFRAMES GetFibTimeframe() const
   {
      if(m_fibTfMode == FIB_LEG_2H) return PERIOD_H2;
      return PERIOD_H1;
   }

   void Init(string symbol)
   {
      m_symbol = symbol;
      if(m_atrHandle != INVALID_HANDLE)
         IndicatorRelease(m_atrHandle);
      m_atrHandle = iATR(m_symbol, GetFibTimeframe(), InpMajorSwingATRPeriod);
   }

   //--- Find the most recent major swing leg on configured timeframe (1H or 2H only, Spec v2.2)
   // Rules: 5 candles per side, leg height >= 2x ATR(14), with leg invalidation check
   bool FindMajor1HSwingLeg(datetime evaluationTime, ENUM_HTF_BIAS bias, HTFFibLeg &outLeg)
   {
      outLeg.isValid = false;
      if(m_symbol == "" || bias == BIAS_NONE)
         return false;

      ENUM_TIMEFRAMES tf = GetFibTimeframe();

      // Ensure ATR handle is ready
      if(m_atrHandle == INVALID_HANDLE)
         m_atrHandle = iATR(m_symbol, tf, InpMajorSwingATRPeriod);

      double atrVal[];
      ArraySetAsSeries(atrVal, true);
      if(CopyBuffer(m_atrHandle, 0, 0, 5, atrVal) < 1)
         return false;

      double currentATR = atrVal[0];
      double minLegHeight = currentATR * InpMajorSwingMinATRFactor;

      // Copy completed bars for major swing scanning (1H or 2H)
      int maxBars = InpBiasLookbackDays * 24;
      if(tf == PERIOD_H2) maxBars = InpBiasLookbackDays * 12 + 20;

      MqlRates rates[];
      ArraySetAsSeries(rates, true);
      int copied = CopyRates(m_symbol, tf, evaluationTime, maxBars + 20, rates);
      if(copied < (InpMajorSwingBarsPerSide * 2 + 10))
         return false;

      // Find major swings (5 candles on each side)
      SwingPoint majorSwings[];
      int swingCount = 0;
      ArrayResize(majorSwings, copied);

      int k = InpMajorSwingBarsPerSide;
      for(int i = copied - (k + 1); i >= (k + 1); i--)
      {
         bool isHigh = true;
         bool isLow  = true;

         // Check k bars on left and right
         for(int j = 1; j <= k; j++)
         {
            if(rates[i].high <= rates[i+j].high || rates[i].high <= rates[i-j].high)
               isHigh = false;
            if(rates[i].low >= rates[i+j].low || rates[i].low >= rates[i-j].low)
               isLow = false;
         }

         if(isHigh)
         {
            majorSwings[swingCount].time     = rates[i].time;
            majorSwings[swingCount].price    = rates[i].high;
            majorSwings[swingCount].isHigh   = true;
            majorSwings[swingCount].barShift = i;
            swingCount++;
         }
         else if(isLow)
         {
            majorSwings[swingCount].time     = rates[i].time;
            majorSwings[swingCount].price    = rates[i].low;
            majorSwings[swingCount].isHigh   = false;
            majorSwings[swingCount].barShift = i;
            swingCount++;
         }
      }

      if(swingCount < 2)
         return false;

      ArrayResize(majorSwings, swingCount);

      // Now pair the most recent major swings to form the reference leg
      // For Bullish bias: We want an upward expansion leg (Low -> High)
      // For Bearish bias: We want a downward expansion leg (High -> Low)
      for(int i = swingCount - 1; i >= 1; i--)
      {
         SwingPoint pNewer = majorSwings[i];
         SwingPoint pOlder = majorSwings[i - 1];

         if(bias == BIAS_BULLISH)
         {
            // Upward leg: older is Low, newer is High
            if(!pOlder.isHigh && pNewer.isHigh && pNewer.price > pOlder.price)
            {
               double height = pNewer.price - pOlder.price;
               if(height >= minLegHeight)
               {
                  // Fib-leg invalidation check: verify price has not traded below swingLow prior to evaluation
                  bool isInvalidated = false;
                  for(int s = pNewer.barShift - 1; s >= 0; s--)
                  {
                     if(rates[s].low < pOlder.price)
                     {
                        isInvalidated = true;
                        break;
                     }
                  }
                  if(isInvalidated)
                     continue;

                  outLeg.swingLow     = pOlder.price;
                  outLeg.swingHigh    = pNewer.price;
                  outLeg.lowTime      = pOlder.time;
                  outLeg.highTime     = pNewer.time;
                  outLeg.isBullishLeg = true;
                  CalculatePocketLevels(outLeg);
                  outLeg.isValid      = true;
                  return true;
               }
            }
         }
         else if(bias == BIAS_BEARISH)
         {
            // Downward leg: older is High, newer is Low
            if(pOlder.isHigh && !pNewer.isHigh && pOlder.price > pNewer.price)
            {
               double height = pOlder.price - pNewer.price;
               if(height >= minLegHeight)
               {
                  // Fib-leg invalidation check: verify price has not traded above swingHigh prior to evaluation
                  bool isInvalidated = false;
                  for(int s = pNewer.barShift - 1; s >= 0; s--)
                  {
                     if(rates[s].high > pOlder.price)
                     {
                        isInvalidated = true;
                        break;
                     }
                  }
                  if(isInvalidated)
                     continue;

                  outLeg.swingHigh    = pOlder.price;
                  outLeg.swingLow     = pNewer.price;
                  outLeg.highTime     = pOlder.time;
                  outLeg.lowTime      = pNewer.time;
                  outLeg.isBullishLeg = false;
                  CalculatePocketLevels(outLeg);
                  outLeg.isValid      = true;
                  return true;
               }
            }
         }
      }

      return false;
   }

   //--- Compute Module 4.1 Institutional Fibonacci levels and Golden Pocket [61.8% - 65.0%]
   void CalculatePocketLevels(HTFFibLeg &leg)
   {
      double diff = leg.swingHigh - leg.swingLow;
      if(diff <= 0.0)
         return;

      leg.eq500 = (leg.swingHigh + leg.swingLow) / 2.0;

      if(leg.isBullishLeg)
      {
         // Retracement moves down from exhaustion (HH) toward origin (HL) into discount
         leg.fib236       = leg.swingHigh - 0.236 * diff;
         leg.fib382       = leg.swingHigh - 0.382 * diff;
         leg.fib618       = leg.swingHigh - (InpFibGoldenRatio / 100.0) * diff;
         leg.fib650       = leg.swingHigh - (InpFibGoldenPocketBound / 100.0) * diff;
         leg.ote705       = leg.swingHigh - (InpFibOTE / 100.0) * diff;
         leg.fib786       = leg.swingHigh - (InpFibDeepFloor / 100.0) * diff;
         // Golden Pocket [61.8% - 65.0%]
         leg.pocketTop    = leg.fib618;
         leg.pocketBottom = leg.fib650;
      }
      else
      {
         // Retracement moves up from exhaustion (LL) toward origin (LH) into premium
         leg.fib236       = leg.swingLow + 0.236 * diff;
         leg.fib382       = leg.swingLow + 0.382 * diff;
         leg.fib618       = leg.swingLow + (InpFibGoldenRatio / 100.0) * diff;
         leg.fib650       = leg.swingLow + (InpFibGoldenPocketBound / 100.0) * diff;
         leg.ote705       = leg.swingLow + (InpFibOTE / 100.0) * diff;
         leg.fib786       = leg.swingLow + (InpFibDeepFloor / 100.0) * diff;
         // Golden Pocket [61.8% - 65.0%]
         leg.pocketBottom = leg.fib618;
         leg.pocketTop    = leg.fib650;
      }
   }

   //--- Verify whether a zone sits entirely inside the 61.8%-78.6% pocket
   bool IsZoneInPocket(const HTFFibLeg &leg, double zoneUpper, double zoneLower)
   {
      if(!leg.isValid)
         return false;

      // Allow a small point tolerance (e.g. 1 point) for floating point precision
      double tol = 0.00001;
      return (zoneUpper <= (leg.pocketTop + tol) && zoneLower >= (leg.pocketBottom - tol));
   }
};
