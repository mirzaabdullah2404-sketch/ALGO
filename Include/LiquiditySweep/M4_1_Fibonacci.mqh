//+------------------------------------------------------------------+
//|                                              M4_1_Fibonacci.mqh |
//|          Session-Based Multi-Asset Liquidity Sweep Strategy v2.4 |
//|     Ported from Python quant_trading_system (Module 4.1 Engine)  |
//|                                  Copyright 2026, Quant Developer |
//+------------------------------------------------------------------+
#property copyright "Quant Developer"
#property link      ""
#property strict

#include "Defines.mqh"
#include "Inputs.mqh"
#include "M3_Trend.mqh"

//+------------------------------------------------------------------+
//| Macro Zone Pricing Classification                               |
//+------------------------------------------------------------------+
enum ENUM_MACRO_ZONE
{
   ZONE_EQUILIBRIUM = 0,
   ZONE_PREMIUM     = 1,
   ZONE_DISCOUNT    = 2
};

//+------------------------------------------------------------------+
//| Module 4.1 Swing Point Structure                                 |
//+------------------------------------------------------------------+
struct M41SwingPoint
{
   int      index;
   datetime time;
   double   price;
   bool     isHigh; // true = HIGH, false = LOW
};

//+------------------------------------------------------------------+
//| Module 4.1 Fibonacci Levels Structure                            |
//+------------------------------------------------------------------+
struct M41FibLevels
{
   ENUM_M3_TREND_BIAS bias;
   string             activeTimeframe; // "2H" or "1H_FALLBACK"

   // Anchors
   double             origin100;       // 1.0 Origin price (HL for Bullish, LH for Bearish)
   datetime           originTime;
   double             exhaustion000;   // 0.0 Exhaustion price (HH for Bullish, LL for Bearish)
   datetime           exhaustionTime;

   // Grid levels
   double             fib236;          // 23.6% Shallow Pullback
   double             fib382;          // 38.2% Retracement
   double             eq500;           // 50.0% Equilibrium Midpoint
   double             fib618;          // 61.8% Golden Ratio Entry
   double             fib650;          // 65.0% Golden Pocket Boundary
   double             ote705;          // 70.5% Optimal Trade Entry (OTE)
   double             deep786;         // 78.6% Deep Retracement Floor

   // Golden Pocket Bounds
   double             goldenPocketMin;
   double             goldenPocketMax;

   double             legRange;
   ENUM_MACRO_ZONE    macroZone;
   bool               isSecondLeg;
   bool               isValid;
};

//+------------------------------------------------------------------+
//| Module 4.1 Fibonacci Engine Class                                |
//+------------------------------------------------------------------+
class CM41FibonacciEngine
{
public:
   static string MacroZoneToString(ENUM_MACRO_ZONE z)
   {
      switch(z)
      {
         case ZONE_PREMIUM:     return "PREMIUM";
         case ZONE_DISCOUNT:    return "DISCOUNT";
         case ZONE_EQUILIBRIUM: return "EQUILIBRIUM";
         default:               return "UNKNOWN";
      }
   }

   //--- Extract macro swings matching MarketStructureEngine.extract_macro_swings
   static void ExtractMacroSwings(const MqlRates &rates[], int n, int order, double minAtrMult, M41SwingPoint &outSwings[])
   {
      ArrayFree(outSwings);
      if(n < (order * 2 + 10))
         return;

      // 1. Calculate ATR(14)
      double tr[];
      ArrayResize(tr, n);
      tr[0] = rates[0].high - rates[0].low;
      for(int i = 1; i < n; i++)
      {
         double hl = rates[i].high - rates[i].low;
         double hpc = MathAbs(rates[i].high - rates[i-1].close);
         double lpc = MathAbs(rates[i].low - rates[i-1].close);
         tr[i] = MathMax(hl, MathMax(hpc, lpc));
      }

      // Rolling mean 14
      double atr = 0.0;
      int period = 14;
      int startIdx = MathMax(0, n - period);
      double sum = 0.0;
      int count = 0;
      for(int i = startIdx; i < n; i++)
      {
         sum += tr[i];
         count++;
      }
      atr = (count > 0 ? sum / count : rates[n-1].high - rates[n-1].low);
      double minDisplacement = atr * minAtrMult;

      // 2. Extract raw swings
      M41SwingPoint raw[];
      int rawCount = 0;
      ArrayResize(raw, n);

      for(int i = order; i < n - order; i++)
      {
         bool isHigh = true;
         bool isLow  = true;
         for(int j = 1; j <= order; j++)
         {
            if(rates[i].high < rates[i - j].high || rates[i].high < rates[i + j].high) isHigh = false;
            if(rates[i].low > rates[i - j].low || rates[i].low > rates[i + j].low)    isLow  = false;
         }
         if(isHigh)
         {
            raw[rawCount].index  = i;
            raw[rawCount].time   = rates[i].time;
            raw[rawCount].price  = rates[i].high;
            raw[rawCount].isHigh = true;
            rawCount++;
         }
         if(isLow)
         {
            raw[rawCount].index  = i;
            raw[rawCount].time   = rates[i].time;
            raw[rawCount].price  = rates[i].low;
            raw[rawCount].isHigh = false;
            rawCount++;
         }
      }

      // Adaptive fallback if < 3 swings and order > 4
      if(rawCount < 3 && order > 4)
      {
         int subOrder = MathMax(4, order - 3);
         rawCount = 0;
         for(int i = subOrder; i < n - subOrder; i++)
         {
            bool isHigh = true;
            bool isLow  = true;
            for(int j = 1; j <= subOrder; j++)
            {
               if(rates[i].high < rates[i - j].high || rates[i].high < rates[i + j].high) isHigh = false;
               if(rates[i].low > rates[i - j].low || rates[i].low > rates[i + j].low)    isLow  = false;
            }
            if(isHigh)
            {
               raw[rawCount].index  = i;
               raw[rawCount].time   = rates[i].time;
               raw[rawCount].price  = rates[i].high;
               raw[rawCount].isHigh = true;
               rawCount++;
            }
            if(isLow)
            {
               raw[rawCount].index  = i;
               raw[rawCount].time   = rates[i].time;
               raw[rawCount].price  = rates[i].low;
               raw[rawCount].isHigh = false;
               rawCount++;
            }
         }
      }

      if(rawCount == 0)
         return;

      // Sort raw swings by index (insertion sort)
      for(int i = 0; i < rawCount - 1; i++)
      {
         for(int j = i + 1; j < rawCount; j++)
         {
            if(raw[j].index < raw[i].index)
            {
               M41SwingPoint tmp = raw[i];
               raw[i] = raw[j];
               raw[j] = tmp;
            }
         }
      }

      // 3. Condensation to alternating swings with minDisplacement filter
      M41SwingPoint alternating[];
      int altCount = 0;
      ArrayResize(alternating, rawCount);

      for(int i = 0; i < rawCount; i++)
      {
         M41SwingPoint s = raw[i];
         if(altCount == 0)
         {
            alternating[altCount++] = s;
            continue;
         }

         int lastIdx = altCount - 1;
         if(s.isHigh == alternating[lastIdx].isHigh)
         {
            if(s.isHigh && s.price > alternating[lastIdx].price)
               alternating[lastIdx] = s;
            else if(!s.isHigh && s.price < alternating[lastIdx].price)
               alternating[lastIdx] = s;
         }
         else
         {
            double diff = MathAbs(s.price - alternating[lastIdx].price);
            if(diff >= minDisplacement)
            {
               alternating[altCount++] = s;
            }
            else
            {
               if(alternating[lastIdx].isHigh && s.isHigh && s.price > alternating[lastIdx].price)
                  alternating[lastIdx] = s;
               else if(!alternating[lastIdx].isHigh && !s.isHigh && s.price < alternating[lastIdx].price)
                  alternating[lastIdx] = s;
            }
         }
      }

      ArrayResize(outSwings, altCount);
      for(int i = 0; i < altCount; i++)
         outSwings[i] = alternating[i];
   }

   //--- Detect BOS and MSS events matching MarketStructureEngine.detect_bos_and_mss
   static void DetectBOSandMSS(const MqlRates &rates[], int n, const M41SwingPoint &swings[],
                               ENUM_M3_TREND_BIAS bias, ENUM_M3_STRUCTURE_EVENT event,
                               double dynamicLevel, double protectedLevel,
                               int &outBosIdx, bool &outBosOccurred,
                               int &outMssIdx, bool &outMssOccurred)
   {
      outBosIdx = n - 1;
      outBosOccurred = (event == M3_EVENT_BOS_BULLISH || event == M3_EVENT_BOS_BEARISH);
      outMssIdx = n - 1;
      outMssOccurred = (event == M3_EVENT_CHOCH_BULLISH || event == M3_EVENT_CHOCH_BEARISH);

      int totalSwings = ArraySize(swings);
      if(totalSwings == 0)
         return;

      // Extract high swings and low swings
      M41SwingPoint highs[], lows[];
      int hCount = 0, lCount = 0;
      ArrayResize(highs, totalSwings);
      ArrayResize(lows, totalSwings);
      for(int i = 0; i < totalSwings; i++)
      {
         if(swings[i].isHigh) highs[hCount++] = swings[i];
         else                 lows[lCount++]  = swings[i];
      }

      // 1. BOS segment detection
      bool isBull = (bias == M3_BIAS_BULLISH || bias == M3_BIAS_STRONG_BULLISH);
      bool isBear = (bias == M3_BIAS_BEARISH || bias == M3_BIAS_STRONG_BEARISH);
      if(isBull && hCount > 0)
      {
         M41SwingPoint ref = highs[hCount - 1];
         int sIdx = ref.index;
         int eIdx = MathMin(n - 1, sIdx + 4);
         for(int i = sIdx + 1; i < n; i++)
         {
            if(rates[i].close > ref.price)
            {
               eIdx = MathMin(n - 1, i + 1);
               outBosOccurred = true;
               break;
            }
         }
         outBosIdx = eIdx;
      }
      else if(isBear && lCount > 0)
      {
         M41SwingPoint ref = lows[lCount - 1];
         int sIdx = ref.index;
         int eIdx = MathMin(n - 1, sIdx + 4);
         for(int i = sIdx + 1; i < n; i++)
         {
            if(rates[i].close < ref.price)
            {
               eIdx = MathMin(n - 1, i + 1);
               outBosOccurred = true;
               break;
            }
         }
         outBosIdx = eIdx;
      }

      // 2. MSS segment detection
      if(isBull && lCount > 0)
      {
         M41SwingPoint ref = lows[lCount - 1];
         int sIdx = ref.index;
         int eIdx = MathMin(n - 1, sIdx + 4);
         for(int i = sIdx + 1; i < n; i++)
         {
            if(rates[i].close > ref.price)
            {
               eIdx = MathMin(n - 1, i + 1);
               outMssOccurred = true;
               break;
            }
         }
         outMssIdx = eIdx;
      }
      else if(isBear && hCount > 0)
      {
         M41SwingPoint ref = highs[hCount - 1];
         int sIdx = ref.index;
         int eIdx = MathMin(n - 1, sIdx + 4);
         for(int i = sIdx + 1; i < n; i++)
         {
            if(rates[i].close < ref.price)
            {
               eIdx = MathMin(n - 1, i + 1);
               outMssOccurred = true;
               break;
            }
         }
         outMssIdx = eIdx;
      }
   }

   //--- Calculate dynamic Fibonacci anchors & grid levels (Module 4.1 Engine)
   static bool CalculateFib(const MqlRates &rates[], int n, ENUM_M3_TREND_BIAS m3Bias,
                            ENUM_M3_STRUCTURE_EVENT m3Event, double dynamicLevel, double protectedLevel,
                            string activeTimeframe, M41FibLevels &out)
   {
      out.isValid = false;
      bool isBull = (m3Bias == M3_BIAS_BULLISH || m3Bias == M3_BIAS_STRONG_BULLISH);
      bool isBear = (m3Bias == M3_BIAS_BEARISH || m3Bias == M3_BIAS_STRONG_BEARISH);
      if(n < 20 || (!isBull && !isBear))
         return false;

      out.bias            = (isBull ? M3_BIAS_BULLISH : M3_BIAS_BEARISH);
      out.activeTimeframe = activeTimeframe;
      out.isSecondLeg     = false;

      // Extract macro swings (order=8, minAtrMult=1.5)
      M41SwingPoint swings[];
      ExtractMacroSwings(rates, n, 8, 1.5, swings);

      // Separate high and low swings
      int totalSwings = ArraySize(swings);
      M41SwingPoint highs[], lows[];
      int hCount = 0, lCount = 0;
      ArrayResize(highs, totalSwings);
      ArrayResize(lows, totalSwings);
      for(int i = 0; i < totalSwings; i++)
      {
         if(swings[i].isHigh) highs[hCount++] = swings[i];
         else                 lows[lCount++]  = swings[i];
      }

      // Fallback if insufficient swings
      if(hCount == 0 || lCount == 0)
      {
         out.origin100       = rates[0].low;
         out.originTime      = rates[0].time;
         out.exhaustion000   = rates[n-1].high;
         out.exhaustionTime  = rates[n-1].time;
         ComputeGrid(rates[n-1].close, out);
         out.isValid         = true;
         return true;
      }

      // Detect BOS & MSS segments
      int bosIdx = 0, mssIdx = 0;
      bool bosOccurred = false, mssOccurred = false;
      DetectBOSandMSS(rates, n, swings, m3Bias, m3Event, dynamicLevel, protectedLevel,
                      bosIdx, bosOccurred, mssIdx, mssOccurred);

      // Determine active expansion scenario
      if(isBull)
      {
         M41SwingPoint recentHigh = highs[hCount - 1];
         M41SwingPoint originSwing;
         ZeroMemory(originSwing);
         bool foundOrigin = false;

         // Second Leg Detection: Look for pullback base (Higher Low) after MSS
         if(mssOccurred)
         {
            for(int i = lCount - 1; i >= 0; i--)
            {
               if(lows[i].index >= mssIdx)
               {
                  originSwing = lows[i];
                  foundOrigin = true;
                  out.isSecondLeg = true;
                  break;
               }
            }
         }

         if(!foundOrigin)
         {
            // Normal continuation: find last low before or at recent high
            for(int i = lCount - 1; i >= 0; i--)
            {
               if(lows[i].index <= recentHigh.index)
               {
                  originSwing = lows[i];
                  foundOrigin = true;
                  break;
               }
            }
            if(!foundOrigin)
               originSwing = lows[lCount - 1];
         }

         out.origin100      = originSwing.price;
         out.originTime     = originSwing.time;
         out.exhaustion000  = recentHigh.price;
         out.exhaustionTime = recentHigh.time;
      }
      else // BEARISH
      {
         M41SwingPoint recentLow = lows[lCount - 1];
         M41SwingPoint originSwing;
         ZeroMemory(originSwing);
         bool foundOrigin = false;

         // Second Leg Detection: Look for pullback peak (Lower High) after MSS
         if(mssOccurred)
         {
            for(int i = hCount - 1; i >= 0; i--)
            {
               if(highs[i].index >= mssIdx)
               {
                  originSwing = highs[i];
                  foundOrigin = true;
                  out.isSecondLeg = true;
                  break;
               }
            }
         }

         if(!foundOrigin)
         {
            // Normal continuation: find last high before or at recent low
            for(int i = hCount - 1; i >= 0; i--)
            {
               if(highs[i].index <= recentLow.index)
               {
                  originSwing = highs[i];
                  foundOrigin = true;
                  break;
               }
            }
            if(!foundOrigin)
               originSwing = highs[hCount - 1];
         }

         out.origin100      = originSwing.price;
         out.originTime     = originSwing.time;
         out.exhaustion000  = recentLow.price;
         out.exhaustionTime = recentLow.time;
      }

      ComputeGrid(rates[n-1].close, out);
      out.isValid = true;
      return true;
   }

   //--- Compute grid ratios and macro zone classification
   static void ComputeGrid(double currentClose, M41FibLevels &out)
   {
      out.legRange = MathAbs(out.exhaustion000 - out.origin100);
      double diff  = out.legRange;

      out.eq500 = (out.origin100 + out.exhaustion000) / 2.0;

      if(out.bias == M3_BIAS_BULLISH)
      {
         // Retracement measured downward from Exhaustion HH toward Origin HL into discount
         out.fib236  = out.exhaustion000 - 0.236 * diff;
         out.fib382  = out.exhaustion000 - 0.382 * diff;
         out.fib618  = out.exhaustion000 - (InpFibGoldenRatio / 100.0) * diff;
         out.fib650  = out.exhaustion000 - (InpFibGoldenPocketBound / 100.0) * diff;
         out.ote705  = out.exhaustion000 - (InpFibOTE / 100.0) * diff;
         out.deep786 = out.exhaustion000 - (InpFibDeepFloor / 100.0) * diff;
      }
      else
      {
         // Retracement measured upward from Exhaustion LL toward Origin LH into premium
         out.fib236  = out.exhaustion000 + 0.236 * diff;
         out.fib382  = out.exhaustion000 + 0.382 * diff;
         out.fib618  = out.exhaustion000 + (InpFibGoldenRatio / 100.0) * diff;
         out.fib650  = out.exhaustion000 + (InpFibGoldenPocketBound / 100.0) * diff;
         out.ote705  = out.exhaustion000 + (InpFibOTE / 100.0) * diff;
         out.deep786 = out.exhaustion000 + (InpFibDeepFloor / 100.0) * diff;
      }

      out.goldenPocketMin = MathMin(out.fib618, out.fib650);
      out.goldenPocketMax = MathMax(out.fib618, out.fib650);

      // Macro zone classification (tol = 0.1% of leg range)
      double tol = diff * 0.001;
      if(MathAbs(currentClose - out.eq500) <= tol)
      {
         out.macroZone = ZONE_EQUILIBRIUM;
      }
      else if(out.bias == M3_BIAS_BULLISH)
      {
         out.macroZone = (currentClose < out.eq500 ? ZONE_DISCOUNT : ZONE_PREMIUM);
      }
      else // BEARISH
      {
         out.macroZone = (currentClose > out.eq500 ? ZONE_PREMIUM : ZONE_DISCOUNT);
      }
   }

   static bool IsInGoldenPocket(const M41FibLevels &fib, double price)
   {
      return (price >= fib.goldenPocketMin && price <= fib.goldenPocketMax);
   }
};
