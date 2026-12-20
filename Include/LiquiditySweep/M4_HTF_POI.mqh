//+------------------------------------------------------------------+
//|                                                 M4_HTF_POI.mqh   |
//|          Session-Based Multi-Asset Liquidity Sweep Strategy v2.4 |
//|          Module 4: Higher-Timeframe (HTF) Point of Interest      |
//|                                  Copyright 2026, Quant Developer |
//+------------------------------------------------------------------+
#property copyright "Quant Developer"
#property link      ""
#property strict

#include "Defines.mqh"
#include "Inputs.mqh"
#include "M3_Trend.mqh"
#include "M4_1_Fibonacci.mqh"

//+------------------------------------------------------------------+
//| Zone Types & Status Definitions                                  |
//+------------------------------------------------------------------+
enum ENUM_M4_ZONE_TYPE
{
   M4_ZONE_NONE         = 0,
   M4_ZONE_FVG          = 1, // Fair Value Gap (Python Module 4.3 parity)
   M4_ZONE_BREAKER      = 2, // Breaker Block (Python Module 4.2 parity)
   M4_ZONE_ORDER_BLOCK  = 3, // Order Block (Spec v2.4 defined)
   M4_ZONE_BPR          = 4, // Balanced Price Range (Spec v2.4 defined)
   M4_ZONE_IFVG         = 5, // Inversion FVG (Spec v2.4 defined)
   M4_ZONE_NESTED_FVG   = 6  // Nested FVG (Spec v2.4 defined)
};

enum ENUM_M4_ZONE_STATUS
{
   M4_STATUS_FRESH                   = 0,
   M4_STATUS_REMAINING_STRONG_POI    = 1,
   M4_STATUS_REMAINING_WEAK          = 2,
   M4_STATUS_UNMITIGATED             = 3,
   M4_STATUS_TAPPED                  = 4,
   M4_STATUS_MITIGATED               = 5,
   M4_STATUS_INVALIDATED             = 6
};

struct M4ZoneRecord
{
   int                 id;
   ENUM_M4_ZONE_TYPE   type;
   string              timeframe;      // "2H" or "1H"
   bool                isBullish;
   datetime            barTime;        // Formation bar time (or anchor time for breaker)
   double              topPrice;
   double              bottomPrice;
   ENUM_M4_ZONE_STATUS status;
   bool                isBeyondAsian;
   bool                isInPremDisc;
   bool                isSpecDefinedOnly;
};

//+------------------------------------------------------------------+
//| Internal Helper Structures for Swing Calculations                |
//+------------------------------------------------------------------+
struct M4InternalSwing
{
   int      idx;
   datetime time;
   double   price;
   string   type; // "HIGH" or "LOW"
};

struct M4RawFVG
{
   int                 idxFormation;
   int                 idxStart;
   datetime            timeFormation;
   bool                isBullish;
   double              top;
   double              bottom;
   double              ceMid;
   ENUM_M4_ZONE_STATUS status;
   bool                isConsecutive;
};

struct M4BreakerCand
{
   bool                isBullish;
   double              top;
   double              bottom;
   int                 anchorIdx;
   datetime            anchorTime;
   int                 breakIdx;
   int                 firstTapIdx;
   ENUM_M4_ZONE_STATUS status;
};

//+------------------------------------------------------------------+
//| Master HTF POI Mapper Engine                                     |
//+------------------------------------------------------------------+
class CM4HTFPOIEngine
{
public:
   static string ZoneTypeToString(ENUM_M4_ZONE_TYPE t)
   {
      switch(t)
      {
         case M4_ZONE_FVG:         return "FVG";
         case M4_ZONE_BREAKER:     return "BREAKER";
         case M4_ZONE_ORDER_BLOCK: return "ORDER_BLOCK";
         case M4_ZONE_BPR:         return "BPR";
         case M4_ZONE_IFVG:        return "IFVG";
         case M4_ZONE_NESTED_FVG:  return "NESTED_FVG";
         default:                  return "NONE";
      }
   }

   static string StatusToString(ENUM_M4_ZONE_STATUS s)
   {
      switch(s)
      {
         case M4_STATUS_FRESH:                return "FRESH";
         case M4_STATUS_REMAINING_STRONG_POI: return "REMAINING_STRONG_POI";
         case M4_STATUS_REMAINING_WEAK:       return "REMAINING_WEAK";
         case M4_STATUS_UNMITIGATED:          return "UNMITIGATED";
         case M4_STATUS_TAPPED:               return "TAPPED";
         case M4_STATUS_MITIGATED:            return "MITIGATED";
         case M4_STATUS_INVALIDATED:          return "INVALIDATED";
         default:                             return "UNKNOWN";
      }
   }

   //+------------------------------------------------------------------+
   //| Map only the closest qualifying zones outside the Asian range    |
   //+------------------------------------------------------------------+
   static int MapQualifyingZones(string symbol, datetime evalTime, ENUM_M3_TREND_BIAS bias,
                                 double eq500, double asianHigh, double asianLow,
                                 M4ZoneRecord &outZones[], int lookback=200, int maxClosest=2)
   {
      ArrayFree(outZones);
      bool isBullish = (bias == M3_BIAS_BULLISH || bias == M3_BIAS_STRONG_BULLISH);
      bool isBearish = (bias == M3_BIAS_BEARISH || bias == M3_BIAS_STRONG_BEARISH);
      if(!isBullish && !isBearish)
         return 0;

      ENUM_M3_TREND_BIAS normBias = (isBullish ? M3_BIAS_BULLISH : M3_BIAS_BEARISH);

      // Determine per-symbol minimum FVG size for iFVG / BPR (FX + Gold + non-FX safe)
      string symUpper = symbol;
      StringToUpper(symUpper);
      double minFVGSize = 0.0003;
      if(StringFind(symUpper, "XAU") >= 0 || StringFind(symUpper, "GOLD") >= 0)
      {
         minFVGSize = 1.00; // Matches SymbolTable.mqh canonical XAUUSD minFVGPoints ($1.00)
      }
      else if(StringFind(symUpper, "JPY") >= 0)
      {
         minFVGSize = 4.0 * 0.01;
      }
      else
      {
         double pt = SymbolInfoDouble(symbol, SYMBOL_POINT);
         int dg = (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS);
         if(dg == 4 || dg == 5 || pt <= 0.0)
            minFVGSize = 3.0 * 0.0001;
         else
            minFVGSize = 30.0 * pt;
      }

      M4ZoneRecord rawZones[];

      // 1. Scan 2H Timeframe
      MqlRates rates2H[];
      int n2H = SafeCopyClosedRates(symbol, PERIOD_H2, evalTime, lookback, rates2H);
      if(n2H >= 30)
      {
         ScanSingleTimeframe(rates2H, n2H, "2H", normBias, eq500, asianHigh, asianLow, minFVGSize, rawZones);
      }
      else
      {
         PrintFormat("[M4 WARNING] %s insufficient 2H history (%d bars, err=%d).", symbol, n2H, GetLastError());
      }

      // 2. Scan 1H Timeframe
      MqlRates rates1H[];
      int n1H = SafeCopyClosedRates(symbol, PERIOD_H1, evalTime, lookback, rates1H);
      if(n1H >= 30)
      {
         ScanSingleTimeframe(rates1H, n1H, "1H", normBias, eq500, asianHigh, asianLow, minFVGSize, rawZones);
      }
      else
      {
         PrintFormat("[M4 WARNING] %s insufficient 1H history (%d bars, err=%d).", symbol, n1H, GetLastError());
      }

      int rawCount = ArraySize(rawZones);
      if(rawCount == 0)
         return 0;

      // 3. Keep ONLY the closest active POIs outside the Asian range
      FilterClosestActivePOIs(rawZones, rawCount, isBullish, asianHigh, asianLow, maxClosest, outZones);

      return ArraySize(outZones);
   }

   //+------------------------------------------------------------------+
   //| Filter and Sort zones: Retain only the closest POIs outside Asian|
   //+------------------------------------------------------------------+
   static void FilterClosestActivePOIs(const M4ZoneRecord &raw[], int rawCount,
                                       bool isBullish, double asianHigh, double asianLow,
                                       int maxClosest, M4ZoneRecord &outZones[])
   {
      ArrayFree(outZones);
      if(rawCount <= 0) return;

      struct ZoneDist
      {
         int    rawIdx;
         double dist;
      };

      ZoneDist list[];
      ArrayResize(list, rawCount);
      int validCount = 0;

      for(int i = 0; i < rawCount; i++)
      {
         double dist = 0.0;
         if(isBullish)
         {
            // Bullish bias: Active sweep must be strictly below Asian Low
            if(raw[i].topPrice <= asianLow)
            {
               dist = asianLow - raw[i].topPrice;
               list[validCount].rawIdx = i;
               list[validCount].dist   = dist;
               validCount++;
            }
         }
         else
         {
            // Bearish bias: Active sweep must be strictly above Asian High
            if(raw[i].bottomPrice >= asianHigh)
            {
               dist = raw[i].bottomPrice - asianHigh;
               list[validCount].rawIdx = i;
               list[validCount].dist   = dist;
               validCount++;
            }
         }
      }

      if(validCount == 0) return;

      ArrayResize(list, validCount);

      // Sort ascending by distance (closest to Asian Range boundary first)
      for(int i = 0; i < validCount - 1; i++)
      {
         int minIdx = i;
         for(int j = i + 1; j < validCount; j++)
         {
            if(list[j].dist < list[minIdx].dist)
               minIdx = j;
         }
         if(minIdx != i)
         {
            ZoneDist temp = list[i];
            list[i] = list[minIdx];
            list[minIdx] = temp;
         }
      }

      int keepCount = (maxClosest > 0 ? MathMin(maxClosest, validCount) : validCount);
      ArrayResize(outZones, keepCount);

      for(int k = 0; k < keepCount; k++)
      {
         int idx = list[k].rawIdx;
         outZones[k] = raw[idx];
         outZones[k].id = k + 1;
      }
   }

private:
   //+------------------------------------------------------------------+
   //| Scan a single timeframe (2H or 1H) for all POI types             |
   //+------------------------------------------------------------------+
   static void ScanSingleTimeframe(const MqlRates &rates[], int n, string tfLabel,
                                   ENUM_M3_TREND_BIAS bias, double eq500,
                                   double asianHigh, double asianLow, double minFVGSize,
                                   M4ZoneRecord &allZones[])
   {
      // A. Scan FVGs (Python Module 4.3 parity with OTE cluster filtering)
      ScanFVGs(rates, n, tfLabel, bias, eq500, asianHigh, asianLow, allZones);

      // B. Scan Breakers (Python Module 4.2 parity with cluster & 48-bar filter)
      ScanBreakers(rates, n, tfLabel, bias, eq500, asianHigh, asianLow, allZones);

      // C. Scan Spec-defined types (OB, iFVG, BPR, Nested FVG)
      ScanSpecDefinedTypes(rates, n, tfLabel, bias, eq500, asianHigh, asianLow, minFVGSize, allZones);
   }

   //+------------------------------------------------------------------+
   //| Exact SMC Swing Extraction (matches Python smc.swing_highs_lows) |
   //+------------------------------------------------------------------+
   static void ExtractSMCSwings(const MqlRates &rates[], int n, int k, M4InternalSwing &swings[])
   {
      ArrayFree(swings);
      if(k <= 0 || n < k * 2 + 1) return;
      int win = k * 2;
      double shl[];
      if(ArrayResize(shl, n) != n) return;
      for(int i = 0; i < n; i++) shl[i] = 0.0; // 0.0 = NaN, 1.0 = High, -1.0 = Low

      for(int i = win - 1; i < n - k; i++)
      {
         int wStart = i - k + 1;
         int wEnd   = i + k + 1;
         double maxV = -DBL_MAX;
         double minV =  DBL_MAX;
         for(int j = wStart; j < wEnd; j++)
         {
            if(rates[j].high > maxV) maxV = rates[j].high;
            if(rates[j].low  < minV) minV = rates[j].low;
         }
         if(rates[i].high == maxV) shl[i] =  1.0;
         else if(rates[i].low == minV) shl[i] = -1.0;
      }

      // Resolve consecutive same-type swings (with safety iteration cap)
      int maxPasses = n + 1;
      for(int pass = 0; pass < maxPasses; pass++)
      {
         int pos[];
         int pCount = 0;
         ArrayResize(pos, n);
         for(int i = 0; i < n; i++)
            if(shl[i] != 0.0) pos[pCount++] = i;
         ArrayResize(pos, pCount);

         if(pCount < 2) break;

         bool toRemove[];
         ArrayResize(toRemove, pCount);
         for(int i = 0; i < pCount; i++) toRemove[i] = false;

         bool anyRemoved = false;
         for(int i = 0; i < pCount - 1; i++)
         {
            int p1 = pos[i];
            int p2 = pos[i+1];
            if(shl[p1] == 1.0 && shl[p2] == 1.0)
            {
               anyRemoved = true;
               if(rates[p1].high < rates[p2].high) toRemove[i] = true;
               else toRemove[i+1] = true;
            }
            else if(shl[p1] == -1.0 && shl[p2] == -1.0)
            {
               anyRemoved = true;
               if(rates[p1].low > rates[p2].low) toRemove[i] = true;
               else toRemove[i+1] = true;
            }
         }

         if(!anyRemoved) break;
         for(int i = 0; i < pCount; i++)
            if(toRemove[i]) shl[pos[i]] = 0.0;
      }

      // Edge endpoints adjustment matching smc.smc.swing_highs_lows
      int finalPos[];
      int fCount = 0;
      ArrayResize(finalPos, n);
      for(int i = 0; i < n; i++)
         if(shl[i] != 0.0) finalPos[fCount++] = i;
      ArrayResize(finalPos, fCount);

      if(fCount > 0)
      {
         if(shl[finalPos[0]] == 1.0) shl[0] = -1.0;
         else if(shl[finalPos[0]] == -1.0) shl[0] = 1.0;

         if(shl[finalPos[fCount-1]] == -1.0) shl[n-1] = 1.0;
         else if(shl[finalPos[fCount-1]] == 1.0) shl[n-1] = -1.0;
      }

      // Extract cleaned alternating swings
      for(int i = 0; i < n; i++)
      {
         if(shl[i] != 0.0)
         {
            int sz = ArraySize(swings);
            string sType = (shl[i] == 1.0 ? "HIGH" : "LOW");
            double sPrice = (shl[i] == 1.0 ? rates[i].high : rates[i].low);

            if(sz == 0 || swings[sz-1].type != sType)
            {
               ArrayResize(swings, sz + 1);
               swings[sz].idx = i;
               swings[sz].time = rates[i].time;
               swings[sz].type = sType;
               swings[sz].price = sPrice;
            }
            else
            {
               // Keep extreme
               if(sType == "HIGH" && sPrice > swings[sz-1].price)
               {
                  swings[sz-1].idx = i;
                  swings[sz-1].time = rates[i].time;
                  swings[sz-1].price = sPrice;
               }
               else if(sType == "LOW" && sPrice < swings[sz-1].price)
               {
                  swings[sz-1].idx = i;
                  swings[sz-1].time = rates[i].time;
                  swings[sz-1].price = sPrice;
               }
            }
         }
      }
   }

   //+------------------------------------------------------------------+
   //| A. FVG Detection & Lifecycle Tracking (Module 4.3 Parity)        |
   //+------------------------------------------------------------------+
   static void ScanFVGs(const MqlRates &rates[], int n, string tfLabel,
                        ENUM_M3_TREND_BIAS bias, double eq500,
                        double asianHigh, double asianLow,
                        M4ZoneRecord &allZones[])
   {
      // Step 1: Extract swings with swing_length = 5
      M4InternalSwing swings[];
      ExtractSMCSwings(rates, n, 5, swings);
      int sCount = ArraySize(swings);

      // Fast lookup array for swing type at candle index
      string swingAtIdx[];
      ArrayResize(swingAtIdx, n);
      for(int i = 0; i < n; i++) swingAtIdx[i] = "";
      for(int s = 0; s < sCount; s++) swingAtIdx[swings[s].idx] = swings[s].type;

      // Step 2: Extract raw 3-candle FVGs
      M4RawFVG raw[];
      int rCount = 0;
      ArrayResize(raw, n);

      for(int i = 2; i < n; i++)
      {
         double high_i  = rates[i].high;
         double low_i   = rates[i].low;
         double high_i2 = rates[i-2].high;
         double low_i2  = rates[i-2].low;

         bool isBull = false;
         bool isBear = false;
         double origBot = 0.0, origTop = 0.0;

         if(low_i > high_i2)
         {
            isBull = true;
            origBot = high_i2;
            origTop = low_i;
         }
         else if(high_i < low_i2)
         {
            isBear = true;
            origBot = high_i;
            origTop = low_i2;
         }

         if(!isBull && !isBear) continue;
         if(origTop <= origBot) continue;

         raw[rCount].idxFormation  = i;
         raw[rCount].idxStart      = i - 2;
         raw[rCount].timeFormation = rates[i].time;
         raw[rCount].isBullish     = isBull;
         raw[rCount].top           = origTop;
         raw[rCount].bottom        = origBot;
         raw[rCount].ceMid         = (origTop + origBot) / 2.0;
         raw[rCount].isConsecutive = false;
         raw[rCount].status        = M4_STATUS_FRESH;
         rCount++;
      }
      ArrayResize(raw, rCount);

      if(rCount == 0) return;

      // Step 3: Group into clusters and apply OTE filtering (Python _filter_consecutive_ote)
      bool keep[];
      ArrayResize(keep, rCount);
      for(int j = 0; j < rCount; j++) keep[j] = true;

      int startClust = 0;
      while(startClust < rCount)
      {
         int endClust = startClust;
         while(endClust + 1 < rCount)
         {
            int prevIdx = raw[endClust].idxFormation;
            int currIdx = raw[endClust+1].idxFormation;
            bool sameDir = (raw[endClust+1].isBullish == raw[startClust].isBullish);
            bool closeEnough = ((currIdx - prevIdx) <= 3);

            bool hasOpposingSwing = false;
            if(sameDir && closeEnough)
            {
               string oppType = (raw[startClust].isBullish ? "LOW" : "HIGH");
               for(int idxB = prevIdx + 1; idxB < currIdx; idxB++)
               {
                  if(swingAtIdx[idxB] == oppType)
                  {
                     hasOpposingSwing = true;
                     break;
                  }
               }
            }

            if(sameDir && closeEnough && !hasOpposingSwing)
            {
               endClust++;
            }
            else break;
         }

         int clustLen = endClust - startClust + 1;
         if(clustLen > 1)
         {
            bool isBull = raw[startClust].isBullish;
            int cStart = raw[startClust].idxStart;
            int cEnd   = raw[endClust].idxFormation;

            double swingLowPrice = 0.0, swingHighPrice = 0.0;
            if(isBull)
            {
               // leg_lows: swing LOW with idx <= cStart (pick last)
               int lastLowIdx = -1;
               for(int s = 0; s < sCount; s++)
                  if(swings[s].type == "LOW" && swings[s].idx <= cStart) lastLowIdx = s;

               if(lastLowIdx == -1)
               {
                  double minL = 999999.0;
                  for(int k = MathMax(0, cStart - 20); k <= cStart; k++)
                     if(rates[k].low < minL) minL = rates[k].low;
                  swingLowPrice = minL;
               }
               else swingLowPrice = swings[lastLowIdx].price;

               // leg_highs: swing HIGH with idx >= cStart (pick first)
               int firstHighIdx = -1;
               for(int s = 0; s < sCount; s++)
                  if(swings[s].type == "HIGH" && swings[s].idx >= cStart) { firstHighIdx = s; break; }

               if(firstHighIdx == -1)
               {
                  double maxH = -1.0;
                  for(int k = cStart; k < MathMin(n, cEnd + 21); k++)
                     if(rates[k].high > maxH) maxH = rates[k].high;
                  swingHighPrice = maxH;
               }
               else swingHighPrice = swings[firstHighIdx].price;

               double legRange = swingHighPrice - swingLowPrice;
               if(legRange <= 0.0)
               {
                  // Python fallback: Cannot compute OTE; keep all!
               }
               else
               {
                  double oteLow  = swingHighPrice - 0.79 * legRange;
                  double oteHigh = swingHighPrice - 0.62 * legRange;
                  int keptCount = 0;
                  for(int m = startClust; m <= endClust; m++)
                  {
                     bool overlap = (raw[m].bottom <= oteHigh && raw[m].top >= oteLow);
                     if(overlap) keptCount++;
                     else keep[m] = false;
                  }
                  if(keptCount == 0)
                  {
                     // Safety fallback: keep closest to midpoint
                     double oteMid = (oteLow + oteHigh) / 2.0;
                     double bestDiff = 999999.0;
                     int bestM = startClust;
                     for(int m = startClust; m <= endClust; m++)
                     {
                        double diff = MathAbs(raw[m].ceMid - oteMid);
                        if(diff < bestDiff) { bestDiff = diff; bestM = m; }
                     }
                     keep[bestM] = true;
                  }
               }
            }
            else // Bearish
            {
               // leg_highs: swing HIGH with idx <= cStart (pick last)
               int lastHighIdx = -1;
               for(int s = 0; s < sCount; s++)
                  if(swings[s].type == "HIGH" && swings[s].idx <= cStart) lastHighIdx = s;

               if(lastHighIdx == -1)
               {
                  double maxH = -1.0;
                  for(int k = MathMax(0, cStart - 20); k <= cStart; k++)
                     if(rates[k].high > maxH) maxH = rates[k].high;
                  swingHighPrice = maxH;
               }
               else swingHighPrice = swings[lastHighIdx].price;

               // leg_lows: swing LOW with idx >= cStart (pick first)
               int firstLowIdx = -1;
               for(int s = 0; s < sCount; s++)
                  if(swings[s].type == "LOW" && swings[s].idx >= cStart) { firstLowIdx = s; break; }

               if(firstLowIdx == -1)
               {
                  double minL = 999999.0;
                  for(int k = cStart; k < MathMin(n, cEnd + 21); k++)
                     if(rates[k].low < minL) minL = rates[k].low;
                  swingLowPrice = minL;
               }
               else swingLowPrice = swings[firstLowIdx].price;

               double legRange = swingHighPrice - swingLowPrice;
               if(legRange <= 0.0)
               {
                  // Python fallback: Cannot compute OTE; keep all!
               }
               else
               {
                  double oteLow  = swingLowPrice + 0.62 * legRange;
                  double oteHigh = swingLowPrice + 0.79 * legRange;
                  int keptCount = 0;
                  for(int m = startClust; m <= endClust; m++)
                  {
                     bool overlap = (raw[m].bottom <= oteHigh && raw[m].top >= oteLow);
                     if(overlap) keptCount++;
                     else keep[m] = false;
                  }
                  if(keptCount == 0)
                  {
                     double oteMid = (oteLow + oteHigh) / 2.0;
                     double bestDiff = 999999.0;
                     int bestM = startClust;
                     for(int m = startClust; m <= endClust; m++)
                     {
                        double diff = MathAbs(raw[m].ceMid - oteMid);
                        if(diff < bestDiff) { bestDiff = diff; bestM = m; }
                     }
                     keep[bestM] = true;
                  }
               }
            }
         }
         startClust = endClust + 1;
      }

      // Step 4: 4-State Lifecycle tracking & filtering
      for(int j = 0; j < rCount; j++)
      {
         if(!keep[j]) continue;

         int i = raw[j].idxFormation;
         bool isBull = raw[j].isBullish;
         double origBot = raw[j].bottom;
         double origTop = raw[j].top;
         double ceMid   = raw[j].ceMid;
         double actTop  = origTop;
         double actBot  = origBot;
         ENUM_M4_ZONE_STATUS status = M4_STATUS_FRESH;

         bool invalidated = false;
         for(int k = i + 1; k < n; k++)
         {
            double bH = rates[k].high;
            double bL = rates[k].low;

            if(isBull)
            {
               if(bL <= origBot) { invalidated = true; break; }
               if(bL < actTop)
               {
                  actTop = bL;
                  if(actTop < ceMid) status = M4_STATUS_REMAINING_WEAK;
                  else               status = M4_STATUS_REMAINING_STRONG_POI;
               }
            }
            else
            {
               if(bH >= origTop) { invalidated = true; break; }
               if(bH > actBot)
               {
                  actBot = bH;
                  if(actBot > ceMid) status = M4_STATUS_REMAINING_WEAK;
                  else               status = M4_STATUS_REMAINING_STRONG_POI;
               }
            }
         }

         if(invalidated) continue;

         // Universal constraints: Direction, Beyond Asian, Premium/Discount
         if(isBull && bias != M3_BIAS_BULLISH) continue;
         if(!isBull && bias != M3_BIAS_BEARISH) continue;

         if(isBull && origTop >= asianLow) continue;
         if(!isBull && origBot <= asianHigh) continue;

         if(isBull && origTop > eq500) continue;
         if(!isBull && origBot < eq500) continue;

         int sz = ArraySize(allZones);
         ArrayResize(allZones, sz + 1);
         allZones[sz].id                = sz + 1;
         allZones[sz].type              = M4_ZONE_FVG;
         allZones[sz].timeframe         = tfLabel;
         allZones[sz].isBullish         = isBull;
         allZones[sz].barTime           = raw[j].timeFormation;
         allZones[sz].topPrice          = origTop;
         allZones[sz].bottomPrice       = origBot;
         allZones[sz].status            = status;
         allZones[sz].isBeyondAsian     = true;
         allZones[sz].isInPremDisc      = true;
         allZones[sz].isSpecDefinedOnly = false;
      }
   }

   //+------------------------------------------------------------------+
   //| B. Breaker Block Detection & Lifecycle (Module 4.2 Parity)       |
   //+------------------------------------------------------------------+
   static void ScanBreakers(const MqlRates &rates[], int n, string tfLabel,
                            ENUM_M3_TREND_BIAS bias, double eq500,
                            double asianHigh, double asianLow,
                            M4ZoneRecord &allZones[])
   {
      M4InternalSwing swings[];
      ExtractSMCSwings(rates, n, 2, swings);
      int sCount = ArraySize(swings);
      if(sCount < 3) return;

      double candleBodies[];
      ArrayResize(candleBodies, n);
      for(int i = 0; i < n; i++)
         candleBodies[i] = MathAbs(rates[i].close - rates[i].open);

      M4BreakerCand candidates[];
      int cCount = 0;
      ArrayResize(candidates, sCount);

      for(int i = 0; i < sCount - 2; i++)
      {
         M4InternalSwing s1 = swings[i];
         M4InternalSwing s2 = swings[i+1];
         M4InternalSwing s3 = swings[i+2];

         // Case 1: Bullish Breaker (S1=LOW, S2=HIGH, S3=LOW where S3 < S1)
         if(s1.type == "LOW" && s2.type == "HIGH" && s3.type == "LOW")
         {
            if(s3.price >= s1.price) continue;
            int hIdx = s2.idx;
            int s1Idx = s1.idx;
            int s3Idx = s3.idx;
            if((hIdx - s1Idx < 2) || (s3Idx - hIdx < 2)) continue;

            double h1Open = rates[hIdx].open;
            double h1Close = rates[hIdx].close;
            double h1High = rates[hIdx].high;
            double h1BodyTop = MathMax(h1Open, h1Close);
            double h1BodyBot = MathMin(h1Open, h1Close);
            double sweepRange = h1High - s3.price;
            double capBottom = h1BodyTop - 0.35 * sweepRange;

            // Multi-candle cluster at peak (matches Python lines 351-371)
            int clusterIndices[];
            ArrayResize(clusterIndices, 1);
            clusterIndices[0] = hIdx;

            // Check immediate prior candle into H1
            if(hIdx - 1 > s1Idx)
            {
               double cpOpen = rates[hIdx-1].open;
               double cpClose = rates[hIdx-1].close;
               double cpTop = MathMax(cpOpen, cpClose);
               double cpBot = MathMin(cpOpen, cpClose);
               if(cpTop >= h1BodyBot && cpBot >= capBottom)
               {
                  int csz = ArraySize(clusterIndices);
                  ArrayResize(clusterIndices, csz + 1);
                  clusterIndices[csz] = hIdx - 1;
               }
            }

            // Check immediate subsequent candle out of H1
            if(ArraySize(clusterIndices) < 3 && hIdx + 1 < s3Idx)
            {
               double c1Open = rates[hIdx+1].open;
               double c1Close = rates[hIdx+1].close;
               double c1Top = MathMax(c1Open, c1Close);
               double c1Bot = MathMin(c1Open, c1Close);
               if(c1Top >= h1BodyBot && c1Bot >= capBottom)
               {
                  int csz = ArraySize(clusterIndices);
                  ArrayResize(clusterIndices, csz + 1);
                  clusterIndices[csz] = hIdx + 1;
               }
            }

            ArraySort(clusterIndices);
            int startK = clusterIndices[0];
            int endK = clusterIndices[ArraySize(clusterIndices)-1];

            double clusterHigh = -999999.0;
            double rawTop = -999999.0;
            double rawBot = 999999.0;
            for(int k = 0; k < ArraySize(clusterIndices); k++)
            {
               int ci = clusterIndices[k];
               if(rates[ci].high > clusterHigh) clusterHigh = rates[ci].high;
               double cTop = MathMax(rates[ci].open, rates[ci].close);
               double cBot = MathMin(rates[ci].open, rates[ci].close);
               if(cTop > rawTop) rawTop = cTop;
               if(cBot < rawBot) rawBot = cBot;
            }

            // 3 bars before extremum check
            int beforeStart = MathMax(0, startK - 3);
            bool failExtremum = false;
            for(int k = beforeStart; k < startK; k++)
               if(rates[k].high > clusterHigh) { failExtremum = true; break; }
            if(failExtremum) continue;

            // 2 bars after extremum check
            int afterEnd = MathMin(n, endK + 3);
            for(int k = endK + 1; k < afterEnd; k++)
               if(rates[k].high > clusterHigh) { failExtremum = true; break; }
            if(failExtremum) continue;

            double zoneTop = rawTop;
            double zoneBottom = MathMax(rawBot, capBottom);
            if(zoneTop <= zoneBottom)
               zoneBottom = MathMin(h1BodyBot, zoneTop - (h1BodyTop - capBottom) * 0.5);

            int anchorIdx = clusterIndices[0];
            datetime anchorTime = rates[anchorIdx].time;
            double zoneHeight = zoneTop - zoneBottom;

            // Decisive displacement break
            int breakIdx = -1;
            bool aborted = false;
            for(int k = s3Idx + 1; k < n; k++)
            {
               if(rates[k].low < s3.price) { aborted = true; break; }
               if(rates[k].close >= zoneTop + 0.15 * zoneHeight)
               {
                  int startRoll = MathMax(0, k - 20);
                  double sumB = 0.0;
                  int cntB = 0;
                  for(int b = startRoll; b < k; b++) { sumB += candleBodies[b]; cntB++; }
                  double meanB = (cntB > 0 ? sumB / cntB : 0.0);
                  if(candleBodies[k] >= 0.8 * meanB)
                  {
                     breakIdx = k;
                     break;
                  }
               }
            }
            if(aborted || breakIdx == -1) continue;

            candidates[cCount].isBullish = true;
            candidates[cCount].top = zoneTop;
            candidates[cCount].bottom = zoneBottom;
            candidates[cCount].anchorIdx = anchorIdx;
            candidates[cCount].anchorTime = anchorTime;
            candidates[cCount].breakIdx = breakIdx;
            candidates[cCount].firstTapIdx = -1;
            candidates[cCount].status = M4_STATUS_UNMITIGATED;
            cCount++;
         }
         // Case 2: Bearish Breaker (S1=HIGH, S2=LOW, S3=HIGH where S3 > S1)
         else if(s1.type == "HIGH" && s2.type == "LOW" && s3.type == "HIGH")
         {
            if(s3.price <= s1.price) continue;
            int lIdx = s2.idx;
            int s1Idx = s1.idx;
            int s3Idx = s3.idx;
            if((lIdx - s1Idx < 2) || (s3Idx - lIdx < 2)) continue;

            double l1Open = rates[lIdx].open;
            double l1Close = rates[lIdx].close;
            double l1Low = rates[lIdx].low;
            double l1BodyBot = MathMin(l1Open, l1Close);
            double l1BodyTop = MathMax(l1Open, l1Close);
            double sweepRange = s3.price - l1Low;
            double capTop = l1BodyBot + 0.35 * sweepRange;

            int clusterIndices[];
            ArrayResize(clusterIndices, 1);
            clusterIndices[0] = lIdx;

            // Check immediate right candles: initial bullish bounce candles out of L1 (at most 2 bars) (matches Python lines 497-512)
            int curr = (rates[lIdx].close >= rates[lIdx].open ? lIdx : lIdx + 1);
            int maxAdd = 2;
            while(curr < s3Idx && maxAdd > 0)
            {
               double c1Open = rates[curr].open;
               double c1Close = rates[curr].close;
               if(c1Close >= c1Open) // bullish bounce candle
               {
                  double c1Top = MathMax(c1Open, c1Close);
                  if(c1Top <= capTop)
                  {
                     bool alreadyIn = false;
                     for(int ci = 0; ci < ArraySize(clusterIndices); ci++)
                        if(clusterIndices[ci] == curr) { alreadyIn = true; break; }
                     if(!alreadyIn)
                     {
                        int csz = ArraySize(clusterIndices);
                        ArrayResize(clusterIndices, csz + 1);
                        clusterIndices[csz] = curr;
                        maxAdd--;
                     }
                     curr++;
                  }
                  else break;
               }
               else break;
            }

            // If single bar, also check immediate left candle if it overlaps L1 body (matches Python lines 514-521)
            if(ArraySize(clusterIndices) < 2 && lIdx - 1 > s1Idx)
            {
               double cpOpen = rates[lIdx-1].open;
               double cpClose = rates[lIdx-1].close;
               double cpTop = MathMax(cpOpen, cpClose);
               double cpBot = MathMin(cpOpen, cpClose);
               if(cpTop >= l1BodyBot && cpBot <= l1BodyTop && cpTop <= capTop)
               {
                  int csz = ArraySize(clusterIndices);
                  ArrayResize(clusterIndices, csz + 1);
                  clusterIndices[csz] = lIdx - 1;
               }
            }

            ArraySort(clusterIndices);
            int startK = clusterIndices[0];
            int endK = clusterIndices[ArraySize(clusterIndices)-1];

            double clusterLow = 999999.0;
            double rawTop = -999999.0;
            double rawBot = 999999.0;
            for(int k = 0; k < ArraySize(clusterIndices); k++)
            {
               int ci = clusterIndices[k];
               if(rates[ci].low < clusterLow) clusterLow = rates[ci].low;
               double cTop = MathMax(rates[ci].open, rates[ci].close);
               double cBot = MathMin(rates[ci].open, rates[ci].close);
               if(cTop > rawTop) rawTop = cTop;
               if(cBot < rawBot) rawBot = cBot;
            }

            int beforeStart = MathMax(0, startK - 3);
            bool failExtremum = false;
            for(int k = beforeStart; k < startK; k++)
               if(rates[k].low < clusterLow) { failExtremum = true; break; }
            if(failExtremum) continue;

            int afterEnd = MathMin(n, endK + 3);
            for(int k = endK + 1; k < afterEnd; k++)
               if(rates[k].low < clusterLow) { failExtremum = true; break; }
            if(failExtremum) continue;

            double zoneBottom = rawBot;
            double zoneTop = MathMin(rawTop, capTop);
            if(zoneTop <= zoneBottom)
               zoneTop = MathMax(l1BodyTop, zoneBottom + (capTop - l1BodyBot) * 0.5);

            int anchorIdx = clusterIndices[0];
            datetime anchorTime = rates[anchorIdx].time;
            double zoneHeight = zoneTop - zoneBottom;

            int breakIdx = -1;
            bool aborted = false;
            for(int k = s3Idx + 1; k < n; k++)
            {
               if(rates[k].high > s3.price) { aborted = true; break; }
               if(rates[k].close <= zoneBottom - 0.15 * zoneHeight)
               {
                  int startRoll = MathMax(0, k - 20);
                  double sumB = 0.0;
                  int cntB = 0;
                  for(int b = startRoll; b < k; b++) { sumB += candleBodies[b]; cntB++; }
                  double meanB = (cntB > 0 ? sumB / cntB : 0.0);
                  if(candleBodies[k] >= 0.8 * meanB)
                  {
                     breakIdx = k;
                     break;
                  }
               }
            }
            if(aborted || breakIdx == -1) continue;

            candidates[cCount].isBullish = false;
            candidates[cCount].top = zoneTop;
            candidates[cCount].bottom = zoneBottom;
            candidates[cCount].anchorIdx = anchorIdx;
            candidates[cCount].anchorTime = anchorTime;
            candidates[cCount].breakIdx = breakIdx;
            candidates[cCount].firstTapIdx = -1;
            candidates[cCount].status = M4_STATUS_UNMITIGATED;
            cCount++;
         }
      }
      ArrayResize(candidates, cCount);

      // Lifecycle and recent window filter
      M4BreakerCand validRecent[];
      int vrCount = 0;
      ArrayResize(validRecent, cCount);

      for(int i = 0; i < cCount; i++)
      {
         bool isBull = candidates[i].isBullish;
         double zTop = candidates[i].top;
         double zBot = candidates[i].bottom;
         int bIdx = candidates[i].breakIdx;
         bool invalidated = false;
         int tapIdx = -1;

         for(int k = bIdx + 1; k < n; k++)
         {
            if(isBull)
            {
               if(rates[k].close < zBot) { invalidated = true; break; }
               if(rates[k].low <= zTop && rates[k].high >= zBot)
               {
                  if(tapIdx == -1) tapIdx = k;
               }
            }
            else
            {
               if(rates[k].close > zTop) { invalidated = true; break; }
               if(rates[k].high >= zBot && rates[k].low <= zTop)
               {
                  if(tapIdx == -1) tapIdx = k;
               }
            }
         }

         if(invalidated) continue;

         candidates[i].firstTapIdx = tapIdx;
         candidates[i].status = (tapIdx != -1 ? M4_STATUS_MITIGATED : M4_STATUS_UNMITIGATED);

         bool isRecentBreak = (bIdx >= n - 48);
         bool isRecentRetest = (tapIdx != -1 && tapIdx >= n - 12);
         if(isRecentBreak || isRecentRetest)
         {
            validRecent[vrCount++] = candidates[i];
         }
      }
      ArrayResize(validRecent, vrCount);

      // Deduplication: remove nested same-direction micro-boxes within 0.25 * height
      M4BreakerCand deduped[];
      int dCount = 0;
      ArrayResize(deduped, vrCount);

      for(int i = 0; i < vrCount; i++)
      {
         double cHeight = validRecent[i].top - validRecent[i].bottom;
         bool isNested = false;

         for(int j = 0; j < dCount; j++)
         {
            if(deduped[j].isBullish == validRecent[i].isBullish)
            {
               double pHeight = deduped[j].top - deduped[j].bottom;
               double tol = 0.25 * MathMax(pHeight, cHeight);
               double pBotExt = deduped[j].bottom - tol;
               double pTopExt = deduped[j].top + tol;

               if(MathMax(validRecent[i].bottom, pBotExt) <= MathMin(validRecent[i].top, pTopExt))
               {
                  isNested = true;
                  break;
               }
            }
         }

         if(!isNested) deduped[dCount++] = validRecent[i];
      }
      ArrayResize(deduped, dCount);

      // Sort descending by recency: max(breakIdx, firstTapIdx) (matches Python lines 754-760)
      for(int a = 0; a < dCount - 1; a++)
      {
         for(int b = a + 1; b < dCount; b++)
         {
            int scoreA = MathMax(deduped[a].breakIdx, deduped[a].firstTapIdx);
            int scoreB = MathMax(deduped[b].breakIdx, deduped[b].firstTapIdx);
            if(scoreB > scoreA)
            {
               M4BreakerCand tmp = deduped[a];
               deduped[a] = deduped[b];
               deduped[b] = tmp;
            }
         }
      }

      // Limit to 2 most recent active breaker blocks (matches Python lines 758-760 & active_breakers property)
      int maxOutput = MathMin(2, dCount);
      for(int i = 0; i < maxOutput; i++)
      {
         // Python active_breakers property strictly retains UNMITIGATED breakers
         if(deduped[i].status != M4_STATUS_UNMITIGATED) continue;

         bool isBull = deduped[i].isBullish;
         double zTop = deduped[i].top;
         double zBot = deduped[i].bottom;

         if(isBull && bias != M3_BIAS_BULLISH) continue;
         if(!isBull && bias != M3_BIAS_BEARISH) continue;

         if(isBull && zTop >= asianLow) continue;
         if(!isBull && zBot <= asianHigh) continue;

         if(isBull && zTop > eq500) continue;
         if(!isBull && zBot < eq500) continue;

         int sz = ArraySize(allZones);
         ArrayResize(allZones, sz + 1);
         allZones[sz].id                = sz + 1;
         allZones[sz].type              = M4_ZONE_BREAKER;
         allZones[sz].timeframe         = tfLabel;
         allZones[sz].isBullish         = isBull;
         allZones[sz].barTime           = deduped[i].anchorTime;
         allZones[sz].topPrice          = zTop;
         allZones[sz].bottomPrice       = zBot;
         allZones[sz].status            = deduped[i].status;
         allZones[sz].isBeyondAsian     = true;
         allZones[sz].isInPremDisc      = true;
         allZones[sz].isSpecDefinedOnly = false;
      }
   }

   //+------------------------------------------------------------------+
   //| C. Spec-Defined Types (OB, iFVG, BPR, Nested FVG)                |
   //+------------------------------------------------------------------+
   static void ScanSpecDefinedTypes(const MqlRates &rates[], int n, string tfLabel,
                                    ENUM_M3_TREND_BIAS bias, double eq500,
                                    double asianHigh, double asianLow, double minFVGSize,
                                    M4ZoneRecord &allZones[])
   {
      // 1. Order Block (OB): Last opposing candle before displacement breakout
      // Rule 3: Accept ONLY UNMITIGATED zones before the kill zone!
      for(int i = 2; i < n - 2; i++)
      {
         if(bias == M3_BIAS_BULLISH && rates[i].close < rates[i].open)
         {
            if(rates[i+1].close > rates[i].high && rates[i+2].close > rates[i].high)
            {
               double top = rates[i].high;
               double bot = rates[i].low;

               bool invalidated = false;
               ENUM_M4_ZONE_STATUS status = M4_STATUS_UNMITIGATED;
               for(int k = i + 2; k < n; k++)
               {
                  if(rates[k].close < bot) { invalidated = true; break; }
                  if(rates[k].low <= top)  { status = M4_STATUS_TAPPED; }
               }
               // Spec rule 3: Only UNMITIGATED accepted before kill zone
               if(!invalidated && status == M4_STATUS_UNMITIGATED && top < asianLow && top <= eq500)
               {
                  int sz = ArraySize(allZones);
                  ArrayResize(allZones, sz + 1);
                  allZones[sz].id                = sz + 1;
                  allZones[sz].type              = M4_ZONE_ORDER_BLOCK;
                  allZones[sz].timeframe         = tfLabel;
                  allZones[sz].isBullish         = true;
                  allZones[sz].barTime           = rates[i].time;
                  allZones[sz].topPrice          = top;
                  allZones[sz].bottomPrice       = bot;
                  allZones[sz].status            = status;
                  allZones[sz].isBeyondAsian     = true;
                  allZones[sz].isInPremDisc      = true;
                  allZones[sz].isSpecDefinedOnly = true;
               }
            }
         }
         else if(bias == M3_BIAS_BEARISH && rates[i].close > rates[i].open)
         {
            if(rates[i+1].close < rates[i].low && rates[i+2].close < rates[i].low)
            {
               double top = rates[i].high;
               double bot = rates[i].low;

               bool invalidated = false;
               ENUM_M4_ZONE_STATUS status = M4_STATUS_UNMITIGATED;
               for(int k = i + 2; k < n; k++)
               {
                  if(rates[k].close > top) { invalidated = true; break; }
                  if(rates[k].high >= bot) { status = M4_STATUS_TAPPED; }
               }
               if(!invalidated && status == M4_STATUS_UNMITIGATED && bot > asianHigh && bot >= eq500)
               {
                  int sz = ArraySize(allZones);
                  ArrayResize(allZones, sz + 1);
                  allZones[sz].id                = sz + 1;
                  allZones[sz].type              = M4_ZONE_ORDER_BLOCK;
                  allZones[sz].timeframe         = tfLabel;
                  allZones[sz].isBullish         = false;
                  allZones[sz].barTime           = rates[i].time;
                  allZones[sz].topPrice          = top;
                  allZones[sz].bottomPrice       = bot;
                  allZones[sz].status            = status;
                  allZones[sz].isBeyondAsian     = true;
                  allZones[sz].isInPremDisc      = true;
                  allZones[sz].isSpecDefinedOnly = true;
               }
            }
         }
      }

      // 2. iFVG: FVG closed through by body
      // Rule 4: Apply per-symbol minimum size to iFVG
      // Rule 3: Accept ONLY UNMITIGATED zones before the kill zone!
      for(int i = 2; i < n; i++)
      {
         if(bias == M3_BIAS_BULLISH && rates[i].high < rates[i-2].low)
         {
            double top = rates[i-2].low;
            double bot = rates[i].high;
            double size = top - bot;
            if(size < minFVGSize) continue;

            int closedThroughIdx = -1;
            for(int k = i + 1; k < n; k++)
            {
               if(rates[k].close > top) { closedThroughIdx = k; break; }
            }
            if(closedThroughIdx != -1)
            {
               bool invalidated = false;
               ENUM_M4_ZONE_STATUS status = M4_STATUS_UNMITIGATED;
               for(int k = closedThroughIdx + 1; k < n; k++)
               {
                  if(rates[k].close < bot) { invalidated = true; break; }
                  if(rates[k].low <= top)  { status = M4_STATUS_TAPPED; }
               }
               if(!invalidated && status == M4_STATUS_UNMITIGATED && top < asianLow && top <= eq500)
               {
                  int sz = ArraySize(allZones);
                  ArrayResize(allZones, sz + 1);
                  allZones[sz].id                = sz + 1;
                  allZones[sz].type              = M4_ZONE_IFVG;
                  allZones[sz].timeframe         = tfLabel;
                  allZones[sz].isBullish         = true;
                  allZones[sz].barTime           = rates[i].time;
                  allZones[sz].topPrice          = top;
                  allZones[sz].bottomPrice       = bot;
                  allZones[sz].status            = status;
                  allZones[sz].isBeyondAsian     = true;
                  allZones[sz].isInPremDisc      = true;
                  allZones[sz].isSpecDefinedOnly = true;
               }
            }
         }
         else if(bias == M3_BIAS_BEARISH && rates[i].low > rates[i-2].high)
         {
            double top = rates[i].low;
            double bot = rates[i-2].high;
            double size = top - bot;
            if(size < minFVGSize) continue;

            int closedThroughIdx = -1;
            for(int k = i + 1; k < n; k++)
            {
               if(rates[k].close < bot) { closedThroughIdx = k; break; }
            }
            if(closedThroughIdx != -1)
            {
               bool invalidated = false;
               ENUM_M4_ZONE_STATUS status = M4_STATUS_UNMITIGATED;
               for(int k = closedThroughIdx + 1; k < n; k++)
               {
                  if(rates[k].close > top) { invalidated = true; break; }
                  if(rates[k].high >= bot) { status = M4_STATUS_TAPPED; }
               }
               if(!invalidated && status == M4_STATUS_UNMITIGATED && bot > asianHigh && bot >= eq500)
               {
                  int sz = ArraySize(allZones);
                  ArrayResize(allZones, sz + 1);
                  allZones[sz].id                = sz + 1;
                  allZones[sz].type              = M4_ZONE_IFVG;
                  allZones[sz].timeframe         = tfLabel;
                  allZones[sz].isBullish         = false;
                  allZones[sz].barTime           = rates[i].time;
                  allZones[sz].topPrice          = top;
                  allZones[sz].bottomPrice       = bot;
                  allZones[sz].status            = status;
                  allZones[sz].isBeyondAsian     = true;
                  allZones[sz].isInPremDisc      = true;
                  allZones[sz].isSpecDefinedOnly = true;
               }
            }
         }
      }

      // 3. Balanced Price Range (BPR): Overlap of a bullish and bearish FVG
      for(int i = 2; i < n; i++)
      {
         if(rates[i].low > rates[i-2].high) // Bullish FVG
         {
            double bullTop = rates[i].low;
            double bullBot = rates[i-2].high;

            for(int j = 2; j < n; j++)
            {
               if(rates[j].high < rates[j-2].low) // Bearish FVG
               {
                  double bearTop = rates[j-2].low;
                  double bearBot = rates[j].high;

                  double ovBot = MathMax(bullBot, bearBot);
                  double ovTop = MathMin(bullTop, bearTop);

                  if(ovTop > ovBot)
                  {
                     double size = ovTop - ovBot;
                     if(size < minFVGSize) continue;

                     int formIdx = MathMax(i, j);
                     bool invalidated = false;
                     ENUM_M4_ZONE_STATUS status = M4_STATUS_UNMITIGATED;
                     for(int k = formIdx + 1; k < n; k++)
                     {
                        if(bias == M3_BIAS_BULLISH)
                        {
                           if(rates[k].close < ovBot) { invalidated = true; break; }
                           if(rates[k].low <= ovTop)  { status = M4_STATUS_TAPPED; }
                        }
                        else if(bias == M3_BIAS_BEARISH)
                        {
                           if(rates[k].close > ovTop) { invalidated = true; break; }
                           if(rates[k].high >= ovBot) { status = M4_STATUS_TAPPED; }
                        }
                     }

                     if(!invalidated && status == M4_STATUS_UNMITIGATED)
                     {
                        bool isBullBpr = (bias == M3_BIAS_BULLISH);
                        bool passFilter = (isBullBpr && ovTop < asianLow && ovTop <= eq500) ||
                                          (!isBullBpr && ovBot > asianHigh && ovBot >= eq500);

                        if(passFilter)
                        {
                           // Merge near-identical overlaps from the same FVG pair or same timeframe
                           bool merged = false;
                           int existingCount = ArraySize(allZones);
                           for(int ex = 0; ex < existingCount; ex++)
                           {
                              if(allZones[ex].type == M4_ZONE_BPR && allZones[ex].timeframe == tfLabel && allZones[ex].isBullish == isBullBpr)
                              {
                                 double exTop = allZones[ex].topPrice;
                                 double exBot = allZones[ex].bottomPrice;
                                 double overlapTop = MathMin(ovTop, exTop);
                                 double overlapBot = MathMax(ovBot, exBot);
                                 if(overlapTop > overlapBot)
                                 {
                                    double overlapLen = overlapTop - overlapBot;
                                    double len1 = ovTop - ovBot;
                                    double len2 = exTop - exBot;
                                    if((overlapLen / MathMax(len1, len2) >= 0.60) || 
                                       (MathAbs(ovTop - exTop) <= (minFVGSize * 0.5) && MathAbs(ovBot - exBot) <= (minFVGSize * 0.5)))
                                    {
                                       allZones[ex].topPrice = MathMax(exTop, ovTop);
                                       allZones[ex].bottomPrice = MathMin(exBot, ovBot);
                                       allZones[ex].barTime = MathMax(allZones[ex].barTime, rates[formIdx].time);
                                       merged = true;
                                       break;
                                    }
                                 }
                              }
                           }

                           if(!merged)
                           {
                              int sz = ArraySize(allZones);
                              ArrayResize(allZones, sz + 1);
                              allZones[sz].id                = sz + 1;
                              allZones[sz].type              = M4_ZONE_BPR;
                              allZones[sz].timeframe         = tfLabel;
                              allZones[sz].isBullish         = isBullBpr;
                              allZones[sz].barTime           = rates[formIdx].time;
                              allZones[sz].topPrice          = ovTop;
                              allZones[sz].bottomPrice       = ovBot;
                              allZones[sz].status            = M4_STATUS_UNMITIGATED;
                              allZones[sz].isBeyondAsian     = true;
                              allZones[sz].isInPremDisc      = true;
                              allZones[sz].isSpecDefinedOnly = true;
                           }
                        }
                     }
                  }
               }
            }
         }
      }

      // 4. Nested FVG: Smaller FVG entirely inside a larger FVG or OB (reclassify in place, no duplicate copies)
      int curZoneCount = ArraySize(allZones);
      for(int i = 0; i < curZoneCount; i++)
      {
         if(allZones[i].type == M4_ZONE_FVG)
         {
            double fTop = allZones[i].topPrice;
            double fBot = allZones[i].bottomPrice;

            for(int j = 0; j < curZoneCount; j++)
            {
               if(i != j && (allZones[j].type == M4_ZONE_FVG || allZones[j].type == M4_ZONE_ORDER_BLOCK))
               {
                  double cTop = allZones[j].topPrice;
                  double cBot = allZones[j].bottomPrice;

                  // Is fvg entirely inside container? (different, smaller zone)
                  if(fTop <= cTop && fBot >= cBot && (cTop - cBot) > (fTop - fBot))
                  {
                     allZones[i].type = M4_ZONE_NESTED_FVG;
                     allZones[i].isSpecDefinedOnly = true;
                     break;
                  }
               }
            }
         }
      }
   }
};
