//+------------------------------------------------------------------+
//|                                                     HTFZones.mqh |
//|          Session-Based Multi-Asset Liquidity Sweep Strategy v2.1 |
//|                                  Copyright 2026, Quant Developer |
//+------------------------------------------------------------------+
#property copyright "Quant Developer"
#property link      ""
#property strict

#include "Defines.mqh"
#include "Inputs.mqh"
#include "SymbolTable.mqh"
#include "FibPocket.mqh"

//+------------------------------------------------------------------+
//| HTF Zone Mapper Class                                            |
//+------------------------------------------------------------------+
class CHTF_Zones
{
private:
   string               m_symbol;
   SymbolConfig         m_cfg;
   HTFZone              m_zones[];
   int                  m_totalZones;
   int                  m_nextZoneId;
   ENUM_FIB_FILTER_MODE m_filterMode;

public:
   CHTF_Zones() : m_symbol(""), m_totalZones(0), m_nextZoneId(1), m_filterMode(InpHTFZoneFibFilterMode) {}
   ~CHTF_Zones() { ClearZones(); }

   void SetFibFilterMode(ENUM_FIB_FILTER_MODE mode) { m_filterMode = mode; }

   void Init(string symbol, const SymbolConfig &cfg)
   {
      m_symbol     = symbol;
      m_cfg        = cfg;
      m_nextZoneId = 1;
      ClearZones();
   }

   void ClearZones()
   {
      ArrayFree(m_zones);
      m_totalZones = 0;
   }

   int TotalZones() const { return m_totalZones; }

   bool GetZone(int index, HTFZone &zone) const
   {
      if(index < 0 || index >= m_totalZones)
         return false;
      zone = m_zones[index];
      return true;
   }

   //--- Map all eligible HTF zones on 2H and 1H ONLY (Spec v2.2)
   // Must satisfy:
   // 1. Appropriate side of Asian Range (Longs < Asian Low, Shorts > Asian High)
   // 2. Fib pocket filter mode (Entire Inside, Proximal in Pocket, or Overlap)
   int MapZones(datetime evaluationTime, ENUM_HTF_BIAS bias, double asianHigh, double asianLow, const HTFFibLeg &fibLeg)
   {
      ClearZones();
      if(bias == BIAS_NONE || !fibLeg.isValid)
         return 0;

      // Scan 2H timeframe first (60 bars = 5 trading days)
      ScanTimeframe(PERIOD_H2, 60, evaluationTime, bias, asianHigh, asianLow, fibLeg);
      // Scan 1H timeframe (72 bars = 3 trading days)
      ScanTimeframe(PERIOD_H1, 72, evaluationTime, bias, asianHigh, asianLow, fibLeg);

      // Identify Nested FVGs (FVGs completely inside an Order Block or larger FVG)
      IdentifyNestedFVGs();

      return m_totalZones;
   }

private:
   //--- Scan a specific timeframe for FVG, OB, BPR, Breaker, and iFVG
   void ScanTimeframe(ENUM_TIMEFRAMES tf, int maxBars, datetime evalTime, ENUM_HTF_BIAS bias, 
                      double asianHigh, double asianLow, const HTFFibLeg &fibLeg)
   {
      MqlRates rates[];
      ArraySetAsSeries(rates, true);
      int copied = CopyRates(m_symbol, tf, evalTime, maxBars, rates);
      if(copied < 15)
         return;

      double minFvgSize = m_cfg.minFVGPoints * m_cfg.pointSize;

      // Temporary arrays to hold raw FVGs for BPR detection
      HTFZone bullishFVGs[];
      HTFZone bearishFVGs[];
      int bFvgCount = 0, sFvgCount = 0;
      ArrayResize(bullishFVGs, copied);
      ArrayResize(bearishFVGs, copied);

      // 1. Detect FVGs
      for(int i = copied - 3; i >= 1; i--)
      {
         // Bullish FVG: Bar[i+2].high < Bar[i].low (with displacement bar i+1 in between)
         // For long bias: lowerPrice = rates[i+2].high, upperPrice = rates[i].low
         if(rates[i].low > rates[i+2].high)
         {
            double lower = rates[i+2].high;
            double upper = rates[i].low;
            if((upper - lower) >= minFvgSize)
            {
               HTFZone z;
               z.id          = m_nextZoneId++;
               z.type        = ZONE_FVG;
               z.timeframe   = tf;
               z.barTime     = rates[i+1].time;
               z.upperPrice  = upper;
               z.lowerPrice  = lower;
               z.isBullish   = true;
               z.inFibPocket = false;
               z.isTapped    = false;
               z.tapTime     = 0;
               z.tapPrice    = 0.0;

               bullishFVGs[bFvgCount++] = z;

               // Check if it got closed through later (Inversion FVG check)
               bool closedThrough = false;
               for(int k = i - 1; k >= 1; k--)
               {
                  if(rates[k].close < lower)
                  {
                     closedThrough = true;
                     break;
                  }
               }

               if(closedThrough)
               {
                  HTFZone ifvg = z;
                  ifvg.id   = m_nextZoneId++;
                  ifvg.type = ZONE_IFVG;
                  // Once inverted, bullish FVG becomes resistance (bearish iFVG)
                  ifvg.isBullish = false;
                  EvaluateAndAddZone(ifvg, bias, asianHigh, asianLow, fibLeg);
               }
               else if(bias == BIAS_BULLISH)
               {
                  EvaluateAndAddZone(z, bias, asianHigh, asianLow, fibLeg);
               }
            }
         }

         // Bearish FVG: Bar[i+2].low > Bar[i].high
         // Upper = rates[i+2].low, Lower = rates[i].high
         if(rates[i+2].low > rates[i].high)
         {
            double upper = rates[i+2].low;
            double lower = rates[i].high;
            if((upper - lower) >= minFvgSize)
            {
               HTFZone z;
               z.id          = m_nextZoneId++;
               z.type        = ZONE_FVG;
               z.timeframe   = tf;
               z.barTime     = rates[i+1].time;
               z.upperPrice  = upper;
               z.lowerPrice  = lower;
               z.isBullish   = false;
               z.inFibPocket = false;
               z.isTapped    = false;
               z.tapTime     = 0;
               z.tapPrice    = 0.0;

               bearishFVGs[sFvgCount++] = z;

               // Check if closed through later (Inversion FVG check)
               bool closedThrough = false;
               for(int k = i - 1; k >= 1; k--)
               {
                  if(rates[k].close > upper)
                  {
                     closedThrough = true;
                     break;
                  }
               }

               if(closedThrough)
               {
                  HTFZone ifvg = z;
                  ifvg.id   = m_nextZoneId++;
                  ifvg.type = ZONE_IFVG;
                  // Inverted bearish FVG becomes support (bullish iFVG)
                  ifvg.isBullish = true;
                  EvaluateAndAddZone(ifvg, bias, asianHigh, asianLow, fibLeg);
               }
               else if(bias == BIAS_BEARISH)
               {
                  EvaluateAndAddZone(z, bias, asianHigh, asianLow, fibLeg);
               }
            }
         }
      }

      // 2. Detect BPR (Balanced Price Range: Overlap of Bullish & Bearish FVG)
      for(int b = 0; b < bFvgCount; b++)
      {
         for(int s = 0; s < sFvgCount; s++)
         {
            double overlapUpper = MathMin(bullishFVGs[b].upperPrice, bearishFVGs[s].upperPrice);
            double overlapLower = MathMax(bullishFVGs[b].lowerPrice, bearishFVGs[s].lowerPrice);

            if(overlapUpper > overlapLower && (overlapUpper - overlapLower) >= (minFvgSize * 0.5))
            {
               HTFZone bpr;
               bpr.id          = m_nextZoneId++;
               bpr.type        = ZONE_BPR;
               bpr.timeframe   = tf;
               bpr.barTime     = MathMax(bullishFVGs[b].barTime, bearishFVGs[s].barTime);
               bpr.upperPrice  = overlapUpper;
               bpr.lowerPrice  = overlapLower;
               bpr.isBullish   = (bias == BIAS_BULLISH);
               bpr.inFibPocket = false;
               bpr.isTapped    = false;
               bpr.tapTime     = 0;
               bpr.tapPrice    = 0.0;

               EvaluateAndAddZone(bpr, bias, asianHigh, asianLow, fibLeg);
            }
         }
      }

      // 3. Detect Order Blocks and Breaker Blocks
      // Bullish OB: Last down candle (close < open) before an upward displacement candle
      // Bearish OB: Last up candle (close > open) before a downward displacement candle
      double avgBody = 0.0;
      for(int i = 1; i <= InpDisplacementLookback && i < copied; i++)
         avgBody += MathAbs(rates[i].close - rates[i].open);
      avgBody /= (double)MathMin(InpDisplacementLookback, copied - 1);

      for(int i = copied - 4; i >= 2; i--)
      {
         double body = MathAbs(rates[i].close - rates[i].open);
         double rng  = rates[i].high - rates[i].low;

         // Check if bar i is a displacement candle
         if(body >= avgBody * InpDisplacementMultiplier && (rng > 0.0 && (body / rng) >= InpDisplacementBodyRatio))
         {
            // Upward displacement -> Bullish OB is the preceding down candle at i+1
            if(rates[i].close > rates[i].open && rates[i+1].close < rates[i+1].open)
            {
               HTFZone ob;
               ob.id          = m_nextZoneId++;
               ob.type        = ZONE_ORDER_BLOCK;
               ob.timeframe   = tf;
               ob.barTime     = rates[i+1].time;
               ob.upperPrice  = rates[i+1].high; // Full candle range
               ob.lowerPrice  = rates[i+1].low;
               ob.isBullish   = true;
               ob.inFibPocket = false;
               ob.isTapped    = false;
               ob.tapTime     = 0;
               ob.tapPrice    = 0.0;

               // Check if closed through (Breaker Block)
               bool closedThrough = false;
               for(int k = i - 1; k >= 1; k--)
               {
                  if(rates[k].close < ob.lowerPrice)
                  {
                     closedThrough = true;
                     break;
                  }
               }

               if(closedThrough)
               {
                  HTFZone breaker = ob;
                  breaker.id   = m_nextZoneId++;
                  breaker.type = ZONE_BREAKER;
                  breaker.isBullish = false; // Failed bullish OB becomes bearish breaker
                  EvaluateAndAddZone(breaker, bias, asianHigh, asianLow, fibLeg);
               }
               else if(bias == BIAS_BULLISH)
               {
                  EvaluateAndAddZone(ob, bias, asianHigh, asianLow, fibLeg);
               }
            }

            // Downward displacement -> Bearish OB is the preceding up candle at i+1
            if(rates[i].close < rates[i].open && rates[i+1].close > rates[i+1].open)
            {
               HTFZone ob;
               ob.id          = m_nextZoneId++;
               ob.type        = ZONE_ORDER_BLOCK;
               ob.timeframe   = tf;
               ob.barTime     = rates[i+1].time;
               ob.upperPrice  = rates[i+1].high;
               ob.lowerPrice  = rates[i+1].low;
               ob.isBullish   = false;
               ob.inFibPocket = false;
               ob.isTapped    = false;
               ob.tapTime     = 0;
               ob.tapPrice    = 0.0;

               // Check if closed through (Breaker Block)
               bool closedThrough = false;
               for(int k = i - 1; k >= 1; k--)
               {
                  if(rates[k].close > ob.upperPrice)
                  {
                     closedThrough = true;
                     break;
                  }
               }

               if(closedThrough)
               {
                  HTFZone breaker = ob;
                  breaker.id   = m_nextZoneId++;
                  breaker.type = ZONE_BREAKER;
                  breaker.isBullish = true; // Failed bearish OB becomes bullish breaker
                  EvaluateAndAddZone(breaker, bias, asianHigh, asianLow, fibLeg);
               }
               else if(bias == BIAS_BEARISH)
               {
                  EvaluateAndAddZone(ob, bias, asianHigh, asianLow, fibLeg);
               }
            }
         }
      }
   }

   //--- Identify Nested FVGs (an FVG sitting entirely inside an Order Block or another FVG)
   void IdentifyNestedFVGs()
   {
      for(int i = 0; i < m_totalZones; i++)
      {
         if(m_zones[i].type == ZONE_FVG)
         {
            for(int j = 0; j < m_totalZones; j++)
            {
               if(i == j) continue;
               if((m_zones[j].type == ZONE_ORDER_BLOCK || m_zones[j].type == ZONE_FVG) &&
                  m_zones[i].isBullish == m_zones[j].isBullish)
               {
                  // If zone i is completely inside zone j
                  if(m_zones[i].upperPrice <= m_zones[j].upperPrice && 
                     m_zones[i].lowerPrice >= m_zones[j].lowerPrice)
                  {
                     m_zones[i].type = ZONE_NESTED_FVG;
                     break;
                  }
               }
            }
         }
      }
   }

   //--- Filter and add zone
   void EvaluateAndAddZone(HTFZone &z, ENUM_HTF_BIAS bias, double asianHigh, double asianLow, const HTFFibLeg &fibLeg)
   {
      // 1. Bias alignment check
      if(bias == BIAS_BULLISH && !z.isBullish)
         return; // Longs only
      if(bias == BIAS_BEARISH && z.isBullish)
         return; // Shorts only

      // 2. Asian range sweep boundary check (M5 rule):
      // Bullish zones must be ENTIRELY below Asian Low
      if(bias == BIAS_BULLISH && z.upperPrice >= asianLow)
         return;

      // Bearish zones must be ENTIRELY above Asian High
      if(bias == BIAS_BEARISH && z.lowerPrice <= asianHigh)
         return;

      // 3. Fib pocket filter (M5 rule):
      double tol = m_cfg.pointSize * 2.0;
      if(m_filterMode == FIB_FILTER_ENTIRE_INSIDE)
      {
         // Strict mode: Entire zone (both bounds) must sit inside the pocket
         if(z.upperPrice > (fibLeg.pocketTop + tol) || z.lowerPrice < (fibLeg.pocketBottom - tol))
            return;
      }
      else if(m_filterMode == FIB_FILTER_PROXIMAL_IN_POCKET)
      {
         // Proximal (entry) edge of zone lies inside the pocket
         double proximalEdge = (z.isBullish ? z.upperPrice : z.lowerPrice);
         if(proximalEdge < (fibLeg.pocketBottom - tol) || proximalEdge > (fibLeg.pocketTop + tol))
            return;
      }
      else // FIB_FILTER_OVERLAP (Recommended default)
      {
         // Zone overlaps the 61.8%-78.6% pocket
         if(z.lowerPrice > (fibLeg.pocketTop + tol) || z.upperPrice < (fibLeg.pocketBottom - tol))
            return;
      }

      z.inFibPocket = true;

      // Prevent exact duplicate zones
      for(int i = 0; i < m_totalZones; i++)
      {
         if(m_zones[i].type == z.type &&
            MathAbs(m_zones[i].upperPrice - z.upperPrice) < tol &&
            MathAbs(m_zones[i].lowerPrice - z.lowerPrice) < tol)
         {
            return;
         }
      }

      int newSize = m_totalZones + 1;
      ArrayResize(m_zones, newSize);
      m_zones[m_totalZones] = z;
      m_totalZones = newSize;
   }

public:
   //--- Audit all raw zones on 2H and 1H before Fib filtering
   int AuditRawZones(datetime evalTime, ENUM_HTF_BIAS bias, double asianHigh, double asianLow,
                     const HTFFibLeg &fibLeg, RawZoneAuditRecord &outAudit[])
   {
      ArrayFree(outAudit);
      int auditCount = 0;
      ENUM_TIMEFRAMES tfs[2] = {PERIOD_H2, PERIOD_H1};
      int maxBars[2] = {60, 72};

      for(int t = 0; t < 2; t++)
      {
         ENUM_TIMEFRAMES tf = tfs[t];
         int bars = maxBars[t];

         MqlRates rates[];
         ArraySetAsSeries(rates, true);
         int copied = CopyRates(m_symbol, tf, evalTime, bars, rates);
         if(copied < 15)
            continue;

         double minFvgSize = m_cfg.minFVGPoints * m_cfg.pointSize;
         double tol = m_cfg.pointSize * 2.0;

         // Detect FVGs
         for(int i = copied - 3; i >= 1; i--)
         {
            // Bullish FVG
            if(rates[i].low > rates[i+2].high)
            {
               double upper = rates[i].low;
               double lower = rates[i+2].high;
               if((upper - lower) >= minFvgSize)
               {
                  bool mitigated = false;
                  for(int k = i - 1; k >= 1; k--)
                  {
                     if(rates[k].low <= upper) { mitigated = true; break; }
                  }

                  RawZoneAuditRecord r;
                  r.id        = auditCount + 1;
                  r.type      = ZONE_FVG;
                  r.timeframe = tf;
                  r.barTime   = rates[i+1].time;
                  r.upperPrice = upper;
                  r.lowerPrice = lower;
                  r.sizePips  = (m_cfg.pipSize > 0 ? (upper - lower) / m_cfg.pipSize : 0);
                  r.isBullish = true;
                  r.isMitigated = mitigated;
                  EvaluateAuditRecord(r, bias, asianHigh, asianLow, fibLeg, tol);

                  ArrayResize(outAudit, auditCount + 1);
                  outAudit[auditCount++] = r;
               }
            }

            // Bearish FVG
            if(rates[i+2].low > rates[i].high)
            {
               double upper = rates[i+2].low;
               double lower = rates[i].high;
               if((upper - lower) >= minFvgSize)
               {
                  bool mitigated = false;
                  for(int k = i - 1; k >= 1; k--)
                  {
                     if(rates[k].high >= lower) { mitigated = true; break; }
                  }

                  RawZoneAuditRecord r;
                  r.id        = auditCount + 1;
                  r.type      = ZONE_FVG;
                  r.timeframe = tf;
                  r.barTime   = rates[i+1].time;
                  r.upperPrice = upper;
                  r.lowerPrice = lower;
                  r.sizePips  = (m_cfg.pipSize > 0 ? (upper - lower) / m_cfg.pipSize : 0);
                  r.isBullish = false;
                  r.isMitigated = mitigated;
                  EvaluateAuditRecord(r, bias, asianHigh, asianLow, fibLeg, tol);

                  ArrayResize(outAudit, auditCount + 1);
                  outAudit[auditCount++] = r;
               }
            }
         }

         // Detect Order Blocks
         double avgBody = 0.0;
         for(int i = 1; i <= InpDisplacementLookback && i < copied; i++)
            avgBody += MathAbs(rates[i].close - rates[i].open);
         avgBody /= (double)MathMin(InpDisplacementLookback, copied - 1);

         for(int i = copied - 4; i >= 2; i--)
         {
            double body = MathAbs(rates[i].close - rates[i].open);
            double rng  = rates[i].high - rates[i].low;

            if(body >= avgBody * InpDisplacementMultiplier && (rng > 0.0 && (body / rng) >= InpDisplacementBodyRatio))
            {
               // Bullish OB
               if(rates[i].close > rates[i].open && rates[i+1].close < rates[i+1].open)
               {
                  double upper = rates[i+1].high;
                  double lower = rates[i+1].low;
                  bool mitigated = false;
                  for(int k = i - 1; k >= 1; k--)
                  {
                     if(rates[k].low <= upper) { mitigated = true; break; }
                  }

                  RawZoneAuditRecord r;
                  r.id        = auditCount + 1;
                  r.type      = ZONE_ORDER_BLOCK;
                  r.timeframe = tf;
                  r.barTime   = rates[i+1].time;
                  r.upperPrice = upper;
                  r.lowerPrice = lower;
                  r.sizePips  = (m_cfg.pipSize > 0 ? (upper - lower) / m_cfg.pipSize : 0);
                  r.isBullish = true;
                  r.isMitigated = mitigated;
                  EvaluateAuditRecord(r, bias, asianHigh, asianLow, fibLeg, tol);

                  ArrayResize(outAudit, auditCount + 1);
                  outAudit[auditCount++] = r;
               }

               // Bearish OB
               if(rates[i].close < rates[i].open && rates[i+1].close > rates[i+1].open)
               {
                  double upper = rates[i+1].high;
                  double lower = rates[i+1].low;
                  bool mitigated = false;
                  for(int k = i - 1; k >= 1; k--)
                  {
                     if(rates[k].high >= lower) { mitigated = true; break; }
                  }

                  RawZoneAuditRecord r;
                  r.id        = auditCount + 1;
                  r.type      = ZONE_ORDER_BLOCK;
                  r.timeframe = tf;
                  r.barTime   = rates[i+1].time;
                  r.upperPrice = upper;
                  r.lowerPrice = lower;
                  r.sizePips  = (m_cfg.pipSize > 0 ? (upper - lower) / m_cfg.pipSize : 0);
                  r.isBullish = false;
                  r.isMitigated = mitigated;
                  EvaluateAuditRecord(r, bias, asianHigh, asianLow, fibLeg, tol);

                  ArrayResize(outAudit, auditCount + 1);
                  outAudit[auditCount++] = r;
               }
            }
         }
      }

      return auditCount;
   }

private:
   //--- Helper to evaluate a raw zone record against all filter rules
   void EvaluateAuditRecord(RawZoneAuditRecord &r, ENUM_HTF_BIAS bias, double asianHigh, double asianLow,
                            const HTFFibLeg &fibLeg, double tol)
   {
      string reasons = "";

      // 1. Direction / Bias alignment
      if(bias == BIAS_NONE)
      {
         r.passDirection = false;
         reasons += "HTF Bias is Unclear (No Trade); ";
      }
      else if(bias == BIAS_BULLISH && !r.isBullish)
      {
         r.passDirection = false;
         reasons += "Direction mismatch (Bearish zone in Bullish bias); ";
      }
      else if(bias == BIAS_BEARISH && r.isBullish)
      {
         r.passDirection = false;
         reasons += "Direction mismatch (Bullish zone in Bearish bias); ";
      }
      else
      {
         r.passDirection = true;
      }

      // 2. Beyond Asian extreme
      r.passAsian = true;
      if(r.isBullish && r.upperPrice >= asianLow)
      {
         r.passAsian = false;
         reasons += StringFormat("Not below Asian Low (Upper %.5f >= AsianLow %.5f); ", r.upperPrice, asianLow);
      }
      if(!r.isBullish && r.lowerPrice <= asianHigh)
      {
         r.passAsian = false;
         reasons += StringFormat("Not above Asian High (Lower %.5f <= AsianHigh %.5f); ", r.lowerPrice, asianHigh);
      }

      // 3. Freshness / Mitigation
      if(r.isMitigated)
      {
         reasons += "Mitigated (already retested); ";
      }

      // 4. Fib Pocket
      if(!fibLeg.isValid)
      {
         r.passFibEntire   = false;
         r.passFibProximal = false;
         r.passFibOverlap  = false;
         reasons += "No qualifying Fib leg exists; ";
      }
      else
      {
         // Entire Inside
         r.passFibEntire = (r.upperPrice <= fibLeg.pocketTop + tol && r.lowerPrice >= fibLeg.pocketBottom - tol);

         // Proximal Edge in pocket
         double proximal = (r.isBullish ? r.upperPrice : r.lowerPrice);
         r.passFibProximal = (proximal >= fibLeg.pocketBottom - tol && proximal <= fibLeg.pocketTop + tol);

         // Overlap
         r.passFibOverlap = !(r.lowerPrice > fibLeg.pocketTop + tol || r.upperPrice < fibLeg.pocketBottom - tol);

         if(!r.passFibEntire)
         {
            if(r.passFibOverlap)
               reasons += StringFormat("Overlaps pocket but exceeds edges [Pkt: %.5f-%.5f]; ", fibLeg.pocketBottom, fibLeg.pocketTop);
            else if(r.passFibProximal)
               reasons += StringFormat("Proximal in pocket but body outside [Pkt: %.5f-%.5f]; ", fibLeg.pocketBottom, fibLeg.pocketTop);
            else
               reasons += StringFormat("Completely outside pocket [Pkt: %.5f-%.5f]; ", fibLeg.pocketBottom, fibLeg.pocketTop);
         }
      }

      if(reasons == "")
         r.rejectionReason = "QUALIFIES (Passes all filters)";
      else
         r.rejectionReason = reasons;
   }
};
