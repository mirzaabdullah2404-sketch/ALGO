//+------------------------------------------------------------------+
//|                                             A4a_SignalEngine.mqh |
//|          Session-Based Multi-Asset Liquidity Sweep Strategy v2.4 |
//|          Phase A4a: Zone Tap, MSS, LTF Fib & Entry Pattern Engine|
//|                                  Copyright 2026, Quant Developer |
//+------------------------------------------------------------------+
#property copyright "Quant Developer"
#property link      ""
#property strict

#include "Defines.mqh"
#include "M3_Trend.mqh"
#include "M4_HTF_POI.mqh"

//+------------------------------------------------------------------+
//| A4a Signal Record for CSV Logging                                |
//+------------------------------------------------------------------+
struct A4aSignalRecord
{
   string   symbol;
   string   evalDate;
   double   asianHigh;
   double   asianLow;
   string   m3Bias;
   double   eq500;
   int      qualifyingZonesCount;
   
   // Zone Tap Stage
   bool     isTapped;
   string   tappedZoneType;
   string   tappedZoneTF;
   datetime tappedZoneBarTime;
   double   tappedZoneTop;
   double   tappedZoneBottom;
   datetime tapTime;
   double   tapPrice;
   double   sweepExtreme;
   
   // MSS Stage
   bool     hasMSS;
   string   mssTF;
   datetime mssTime;
   double   mssPrice;
   datetime dispBarTime;
   double   dispBody;
   double   dispRange;
   double   dispAvgBody;
   
   // LTF Fib Pocket Stage
   double   fibSweepExtreme;
   double   fibDispClose;
   double   fib618;
   double   fib786;
   double   fib700;
   
   // Entry Pattern Stage
   bool     hasPattern;
   string   chosenPatternType;
   string   chosenPatternTF;
   datetime chosenPatternBarTime;
   double   chosenPatternTop;
   double   chosenPatternBottom;
   double   chosenPatternEntryPrice;
   double   distToMidline700;

   // Entry Fill Stage
   bool     isEntryFilled;
   datetime entryFillTime;
   double   entryFillPrice;
   
   // Final Status & Invalidation
   string   status;           // QUALIFIED_SIGNAL, CANCELLED_SWEEP_VIOLATED, CANCELLED_TIMEOUT_2400, NO_TAP, NO_MSS, NO_PATTERN_IN_POCKET
   datetime cancelTime;
   double   cancelPrice;
   string   cancelReason;
};

//+------------------------------------------------------------------+
//| Internal Swing for LTF 5M / 1M                                   |
//+------------------------------------------------------------------+
struct A4aLTFSwing
{
   int      idx;
   datetime time;
   double   price;
   string   type; // "HIGH" or "LOW"
};

//+------------------------------------------------------------------+
//| Internal Entry Pattern Candidate                                 |
//+------------------------------------------------------------------+
struct A4aPatternCandidate
{
   string   type; // "ORDER_BLOCK", "FVG", "NESTED_FVG", "BREAKER", "IFVG"
   string   tf;
   datetime barTime;
   double   topPrice;
   double   bottomPrice;
   double   entryPrice;
   double   distToMidline;
   int      priority; // 1=OB, 2=FVG, 3=NESTED_FVG, 4=BREAKER, 5=IFVG
};

//+------------------------------------------------------------------+
//| Phase A4a Engine Class                                           |
//+------------------------------------------------------------------+
class CA4aSignalEngine
{
public:
   //--- Extract 2-candle swings (swing high/low = 2 candles each side)
   static void Extract2CandleSwings(const MqlRates &rates[], int n, A4aLTFSwing &swings[])
   {
      ArrayFree(swings);
      int count = 0;
      int cap = n;
      ArrayResize(swings, cap);

      for(int i = 2; i <= n - 3; i++)
      {
         bool isHigh = (rates[i].high > rates[i-1].high && rates[i].high > rates[i-2].high &&
                        rates[i].high > rates[i+1].high && rates[i].high > rates[i+2].high);
         bool isLow  = (rates[i].low  < rates[i-1].low  && rates[i].low  < rates[i-2].low  &&
                        rates[i].low  < rates[i+1].low  && rates[i].low  < rates[i+2].low);

         if(isHigh)
         {
            swings[count].idx   = i;
            swings[count].time  = rates[i].time;
            swings[count].price = rates[i].high;
            swings[count].type  = "HIGH";
            count++;
         }
         if(isLow)
         {
            swings[count].idx   = i;
            swings[count].time  = rates[i].time;
            swings[count].price = rates[i].low;
            swings[count].type  = "LOW";
            count++;
         }
      }
      ArrayResize(swings, count);
   }

   //--- Calculate average body size of preceding N candles
   static double GetAvgBodySize(const MqlRates &rates[], int startIdx, int lookback)
   {
      double sum = 0.0;
      int count = 0;
      for(int i = startIdx; i >= 0 && count < lookback; i--)
      {
         sum += MathAbs(rates[i].close - rates[i].open);
         count++;
      }
      return (count > 0 ? (sum / count) : 0.0);
   }

   //--- Process daily simulation from 09:00 to 24:00 server time
   static void ProcessDayA4a(string sym, datetime evalDate, ENUM_M3_TREND_BIAS bias, double eq500,
                             double asianHigh, double asianLow, const M4ZoneRecord &qualifyingZones[],
                             A4aSignalRecord &rec,
                             int dispLookback = 14, double dispMult = 1.5, double dispPct = 0.60)
   {
      // Initialize Record
      rec.symbol               = sym;
      rec.evalDate             = TimeToString(evalDate, TIME_DATE|TIME_MINUTES);
      rec.asianHigh            = asianHigh;
      rec.asianLow             = asianLow;
      rec.m3Bias               = (bias == M3_BIAS_BULLISH ? "BULLISH" : (bias == M3_BIAS_BEARISH ? "BEARISH" : "UNCLEAR"));
      rec.eq500                = eq500;
      rec.qualifyingZonesCount = ArraySize(qualifyingZones);
      
      rec.isTapped             = false;
      rec.tappedZoneType       = "NONE";
      rec.tappedZoneTF         = "NONE";
      rec.tappedZoneBarTime    = 0;
      rec.tappedZoneTop        = 0.0;
      rec.tappedZoneBottom     = 0.0;
      rec.tapTime              = 0;
      rec.tapPrice             = 0.0;
      rec.sweepExtreme         = 0.0;
      
      rec.hasMSS               = false;
      rec.mssTF                = "NONE";
      rec.mssTime              = 0;
      rec.mssPrice             = 0.0;
      rec.dispBarTime          = 0;
      rec.dispBody             = 0.0;
      rec.dispRange            = 0.0;
      rec.dispAvgBody          = 0.0;
      
      rec.fibSweepExtreme      = 0.0;
      rec.fibDispClose         = 0.0;
      rec.fib618               = 0.0;
      rec.fib786               = 0.0;
      rec.fib700               = 0.0;
      
      rec.hasPattern           = false;
      rec.chosenPatternType    = "NONE";
      rec.chosenPatternTF      = "NONE";
      rec.chosenPatternBarTime = 0;
      rec.chosenPatternTop     = 0.0;
      rec.chosenPatternBottom  = 0.0;
      rec.chosenPatternEntryPrice = 0.0;
      rec.distToMidline700     = 0.0;

      rec.isEntryFilled        = false;
      rec.entryFillTime        = 0;
      rec.entryFillPrice       = 0.0;
      
      rec.status               = "NO_QUALIFYING_ZONES";
      rec.cancelTime           = 0;
      rec.cancelPrice          = 0.0;
      rec.cancelReason         = "No qualifying zones at 09:00 snapshot";

      if(rec.qualifyingZonesCount == 0 || bias == M3_BIAS_UNCLEAR)
         return;

      bool isBull = (bias == M3_BIAS_BULLISH);
      double pipVal = (StringFind(sym, "JPY") >= 0 ? 0.01 : (StringFind(sym, "XAU") >= 0 ? 0.10 : 0.0001));

      // Define Kill Zone Window (09:00 to 24:00 server time)
      datetime kzStart = evalDate;            // 09:00 server time
      datetime kzEnd   = evalDate + 15 * 3600; // 24:00 server time

      // Copy 1M rates during Kill Zone to simulate tick tap & watch for taps
      MqlRates rates1M[];
      ArraySetAsSeries(rates1M, false);
      int n1M = CopyRates(sym, PERIOD_M1, kzStart, kzEnd, rates1M);
      if(n1M < 10)
      {
         rec.status = "NO_DATA";
         rec.cancelReason = "Insufficient 1M data in Kill Zone";
         return;
      }

      // Step 1: Watch for Zone Tap on 1M / tick data
      int tapIdx = -1;
      int tappedZoneIdx = -1;

      for(int i = 0; i < n1M; i++)
      {
         for(int z = 0; z < rec.qualifyingZonesCount; z++)
         {
            if(isBull)
            {
               // Bullish bias: tapped when low touches/penetrates upper boundary of discount zone
               if(rates1M[i].low <= qualifyingZones[z].topPrice)
               {
                  tapIdx = i;
                  tappedZoneIdx = z;
                  break;
               }
            }
            else
            {
               // Bearish bias: tapped when high touches/penetrates lower boundary of premium zone
               if(rates1M[i].high >= qualifyingZones[z].bottomPrice)
               {
                  tapIdx = i;
                  tappedZoneIdx = z;
                  break;
               }
            }
         }
         if(tapIdx >= 0) break;
      }

      if(tapIdx < 0)
      {
         rec.status = "NO_TAP";
         rec.cancelReason = "No qualifying zone tapped before 24:00";
         return;
      }

      // Record Tap Details
      rec.isTapped             = true;
      rec.tappedZoneType       = CM4HTFPOIEngine::ZoneTypeToString(qualifyingZones[tappedZoneIdx].type);
      rec.tappedZoneTF         = qualifyingZones[tappedZoneIdx].timeframe;
      rec.tappedZoneBarTime    = qualifyingZones[tappedZoneIdx].barTime;
      rec.tappedZoneTop        = qualifyingZones[tappedZoneIdx].topPrice;
      rec.tappedZoneBottom     = qualifyingZones[tappedZoneIdx].bottomPrice;
      rec.tapTime              = rates1M[tapIdx].time;
      rec.tapPrice             = (isBull ? qualifyingZones[tappedZoneIdx].topPrice : qualifyingZones[tappedZoneIdx].bottomPrice);
      
      double sweepExtreme = (isBull ? rates1M[tapIdx].low : rates1M[tapIdx].high);
      rec.sweepExtreme = sweepExtreme;

      // Step 2: After tap, watch 5M and 1M for MSS
      // Check 5M first (primary LTF) and 1M concurrently
      ENUM_TIMEFRAMES checkTFs[2] = {PERIOD_M5, PERIOD_M1};
      string tfLabels[2] = {"5M", "1M"};

      bool mssFound = false;
      string mssWinnerTF = "NONE";
      datetime mssWinnerTime = 0;
      double mssWinnerPrice = 0.0;
      datetime dispTime = 0;
      double dispClose = 0.0;
      double dispBody = 0.0;
      double dispRange = 0.0;
      double dispAvgBody = 0.0;
      int mss1MIdx = -1;

      // Track sweep extreme bar by bar across the kill zone after tap
      for(int i = tapIdx; i < n1M; i++)
      {
         datetime curTime = rates1M[i].time;

         // Check if zone was completely invalidated by a close beyond far boundary
         if(isBull && rates1M[i].close < qualifyingZones[tappedZoneIdx].bottomPrice)
         {
            rec.cancelTime = curTime;
            rec.cancelPrice = rates1M[i].close;
            rec.status = "CANCELLED_SWEEP_VIOLATED";
            rec.cancelReason = "Candle close breached tapped POI bottom boundary";
            return;
         }
         else if(!isBull && rates1M[i].close > qualifyingZones[tappedZoneIdx].topPrice)
         {
            rec.cancelTime = curTime;
            rec.cancelPrice = rates1M[i].close;
            rec.status = "CANCELLED_SWEEP_VIOLATED";
            rec.cancelReason = "Candle close breached tapped POI top boundary";
            return;
         }

         // Update sweep extreme during the sweep phase
         if(isBull)  sweepExtreme = MathMin(sweepExtreme, rates1M[i].low);
         else        sweepExtreme = MathMax(sweepExtreme, rates1M[i].high);
         rec.sweepExtreme = sweepExtreme;

         // Check for MSS on 5M and 1M on completed bars at curTime
         for(int t = 0; t < 2; t++)
         {
            ENUM_TIMEFRAMES ltf = checkTFs[t];
            MqlRates ltfRates[];
            ArraySetAsSeries(ltfRates, false);
            int nLTF = CopyRates(sym, ltf, kzStart - 3600*4, curTime, ltfRates);
            if(nLTF < 20) continue;

            // Only evaluate on freshly closed LTF candle
            int lastBar = nLTF - 1;
            if(ltfRates[lastBar].time < rec.tapTime) continue;

            A4aLTFSwing swings[];
            Extract2CandleSwings(ltfRates, nLTF - 1, swings);
            int sCount = ArraySize(swings);
            if(sCount == 0) continue;

            // Find latest opposing swing prior to the current bar
            int oppSwingIdx = -1;
            string targetSwingType = (isBull ? "HIGH" : "LOW");
            for(int s = sCount - 1; s >= 0; s--)
            {
               if(swings[s].type == targetSwingType && swings[s].time >= rec.tapTime - 3600*2 && swings[s].idx < lastBar)
               {
                  oppSwingIdx = s;
                  break;
               }
            }

            if(oppSwingIdx < 0) continue;

            double oppPrice = swings[oppSwingIdx].price;
            bool broke = (isBull ? (ltfRates[lastBar].close > oppPrice) : (ltfRates[lastBar].close < oppPrice));

            if(broke)
            {
               // Check Displacement conditions
               double body = MathAbs(ltfRates[lastBar].close - ltfRates[lastBar].open);
               double rng  = ltfRates[lastBar].high - ltfRates[lastBar].low;
               double avgB = GetAvgBodySize(ltfRates, lastBar - 1, dispLookback);

               bool passDispBody  = (avgB > 0.0 && body >= (dispMult * avgB));
               bool passDispRatio = (rng > 0.0 && body >= (dispPct * rng));

               if(!InpRequireMSSDisplacement || (passDispBody && passDispRatio))
               {
                  mssFound       = true;
                  mssWinnerTF    = tfLabels[t];
                  mssWinnerTime  = ltfRates[lastBar].time;
                  mssWinnerPrice = ltfRates[lastBar].close;
                  dispTime       = ltfRates[lastBar].time;
                  dispClose      = ltfRates[lastBar].close;
                  dispBody       = body;
                  dispRange      = rng;
                  dispAvgBody    = avgB;
                  mss1MIdx       = i;
                  break;
               }
            }
         }

         if(mssFound) break;
      }

      if(!mssFound)
      {
         rec.status = "NO_MSS";
         rec.cancelReason = "No MSS with valid displacement confirmed before 24:00";
         return;
      }

      // Record MSS Details
      rec.hasMSS          = true;
      rec.mssTF           = mssWinnerTF;
      rec.mssTime         = mssWinnerTime;
      rec.mssPrice        = mssWinnerPrice;
      rec.dispBarTime     = dispTime;
      rec.dispBody        = dispBody;
      rec.dispRange       = dispRange;
      rec.dispAvgBody     = dispAvgBody;

      // Step 3: Draw LTF Fibonacci across the MSS Move
      // From sweepExtreme to furthest close of displacement (dispClose)
      double legRange = MathAbs(dispClose - sweepExtreme);
      if(legRange <= 0.0)
      {
         rec.status = "NO_LEG_RANGE";
         rec.cancelReason = "MSS move range is zero";
         return;
      }

      double fib618 = 0.0, fib786 = 0.0, fib700 = 0.0;
      double pocketTop = 0.0, pocketBottom = 0.0;

      if(isBull)
      {
         // Bullish: sweepExtreme is bottom (1.0), dispClose is top (0.0)
         fib618 = dispClose - 0.618 * legRange;
         fib786 = dispClose - 0.786 * legRange;
         fib700 = dispClose - 0.700 * legRange;
         pocketTop    = fib618;
         pocketBottom = fib786;
      }
      else
      {
         // Bearish: sweepExtreme is top (1.0), dispClose is bottom (0.0)
         fib618 = dispClose + 0.618 * legRange;
         fib786 = dispClose + 0.786 * legRange;
         fib700 = dispClose + 0.700 * legRange;
         pocketTop    = fib786;
         pocketBottom = fib618;
      }

      rec.fibSweepExtreme = sweepExtreme;
      rec.fibDispClose    = dispClose;
      rec.fib618          = fib618;
      rec.fib786          = fib786;
      rec.fib700          = fib700;

      // Step 4: Scan Entry Patterns inside the Fib Pocket
      // Priority: (1) OB, (2) FVG, (3) Nested FVG, (4) Breaker, (5) iFVG
      // Load LTF candles on mssWinnerTF from rec.tapTime to dispTime
      ENUM_TIMEFRAMES mssTfEnum = (mssWinnerTF == "5M" ? PERIOD_M5 : PERIOD_M1);
      MqlRates moveRates[];
      ArraySetAsSeries(moveRates, false);
      int nMove = CopyRates(sym, mssTfEnum, rec.tapTime - 3600, dispTime + 300, moveRates);

      A4aPatternCandidate candidates[];
      int candCount = 0;
      ArrayResize(candidates, 50);

      double minFvgSize = (StringFind(sym, "JPY") >= 0 ? 0.04 : (StringFind(sym, "XAU") >= 0 ? 0.40 : 0.0003));

      // 1. Order Block (OB): Last opposing candle before displacement
      for(int i = nMove - 2; i >= 1; i--)
      {
         bool isOpposing = (isBull ? (moveRates[i].close < moveRates[i].open) : (moveRates[i].close > moveRates[i].open));
         if(isOpposing)
         {
            double obTop = moveRates[i].high;
            double obBot = moveRates[i].low;
            bool inPocket = (isBull ? (obTop >= pocketBottom && obBot <= pocketTop) : (obBot <= pocketTop && obTop >= pocketBottom));
            if(inPocket)
            {
               candidates[candCount].type          = "ORDER_BLOCK";
               candidates[candCount].tf            = mssWinnerTF;
               candidates[candCount].barTime       = moveRates[i].time;
               candidates[candCount].topPrice      = obTop;
               candidates[candCount].bottomPrice   = obBot;
               candidates[candCount].entryPrice    = (isBull ? obTop : obBot);
               candidates[candCount].distToMidline = MathAbs(((obTop + obBot) / 2.0) - fib700);
               candidates[candCount].priority      = 1;
               candCount++;
               break; // Take the primary opposing OB before displacement
            }
         }
      }

      // 2. FVG: 3-candle gap inside the pocket
      for(int i = 2; i < nMove; i++)
      {
         bool isFvgBull = (moveRates[i].low > moveRates[i-2].high);
         bool isFvgBear = (moveRates[i].high < moveRates[i-2].low);

         if((isBull && isFvgBull) || (!isBull && isFvgBear))
         {
            double fvgTop = (isBull ? moveRates[i].low : moveRates[i-2].low);
            double fvgBot = (isBull ? moveRates[i-2].high : moveRates[i].high);
            if(fvgTop > fvgBot && (fvgTop - fvgBot) >= minFvgSize)
            {
               bool inPocket = (isBull ? (fvgTop >= pocketBottom && fvgBot <= pocketTop) : (fvgBot <= pocketTop && fvgTop >= pocketBottom));
               if(inPocket)
               {
                  candidates[candCount].type          = "FVG";
                  candidates[candCount].tf            = mssWinnerTF;
                  candidates[candCount].barTime       = moveRates[i].time;
                  candidates[candCount].topPrice      = fvgTop;
                  candidates[candCount].bottomPrice   = fvgBot;
                  candidates[candCount].entryPrice    = (isBull ? fvgTop : fvgBot);
                  candidates[candCount].distToMidline = MathAbs(((fvgTop + fvgBot) / 2.0) - fib700);
                  candidates[candCount].priority      = 2;
                  candCount++;
               }
            }
         }
      }

      // 3. Nested FVG: 1M FVG inside a 5M FVG inside the pocket
      if(mssWinnerTF == "5M")
      {
         MqlRates rates1M_fvg[];
         ArraySetAsSeries(rates1M_fvg, false);
         int n1Mf = CopyRates(sym, PERIOD_M1, rec.tapTime - 3600, dispTime + 300, rates1M_fvg);
         for(int i = 2; i < n1Mf; i++)
         {
            bool is1MFvgBull = (rates1M_fvg[i].low > rates1M_fvg[i-2].high);
            bool is1MFvgBear = (rates1M_fvg[i].high < rates1M_fvg[i-2].low);

            if((isBull && is1MFvgBull) || (!isBull && is1MFvgBear))
            {
               double nTop = (isBull ? rates1M_fvg[i].low : rates1M_fvg[i-2].low);
               double nBot = (isBull ? rates1M_fvg[i-2].high : rates1M_fvg[i].high);
               if(nTop > nBot && (nTop - nBot) >= (minFvgSize * 0.3))
               {
                  // Check if strictly inside pocket
                  bool inPocket = (isBull ? (nTop >= pocketBottom && nBot <= pocketTop) : (nBot <= pocketTop && nTop >= pocketBottom));
                  if(inPocket)
                  {
                     // Check if strictly nested inside an existing 5M FVG candidate
                     bool isNested = false;
                     for(int c = 0; c < candCount; c++)
                     {
                        if(candidates[c].type == "FVG" && nTop <= candidates[c].topPrice && nBot >= candidates[c].bottomPrice && (nTop - nBot) < (candidates[c].topPrice - candidates[c].bottomPrice))
                        {
                           isNested = true;
                           break;
                        }
                     }
                     if(isNested)
                     {
                        candidates[candCount].type          = "NESTED_FVG";
                        candidates[candCount].tf            = "1M";
                        candidates[candCount].barTime       = rates1M_fvg[i].time;
                        candidates[candCount].topPrice      = nTop;
                        candidates[candCount].bottomPrice   = nBot;
                        candidates[candCount].entryPrice    = (isBull ? nTop : nBot);
                        candidates[candCount].distToMidline = MathAbs(((nTop + nBot) / 2.0) - fib700);
                        candidates[candCount].priority      = 3;
                        candCount++;
                     }
                  }
               }
            }
         }
      }

      // 4. Breaker Block: Opposing OB closed through by body during the move
      for(int i = 1; i < nMove - 1; i++)
      {
         bool wasOpp = (isBull ? (moveRates[i].close > moveRates[i].open) : (moveRates[i].close < moveRates[i].open));
         if(wasOpp)
         {
            double bTop = moveRates[i].high;
            double bBot = moveRates[i].low;
            bool brokenThrough = false;
            for(int k = i + 1; k < nMove; k++)
            {
               if(isBull && moveRates[k].close > bTop) { brokenThrough = true; break; }
               if(!isBull && moveRates[k].close < bBot) { brokenThrough = true; break; }
            }
            if(brokenThrough)
            {
               bool inPocket = (isBull ? (bTop >= pocketBottom && bBot <= pocketTop) : (bBot <= pocketTop && bTop >= pocketBottom));
               if(inPocket)
               {
                  candidates[candCount].type          = "BREAKER";
                  candidates[candCount].tf            = mssWinnerTF;
                  candidates[candCount].barTime       = moveRates[i].time;
                  candidates[candCount].topPrice      = bTop;
                  candidates[candCount].bottomPrice   = bBot;
                  candidates[candCount].entryPrice    = (isBull ? bTop : bBot);
                  candidates[candCount].distToMidline = MathAbs(((bTop + bBot) / 2.0) - fib700);
                  candidates[candCount].priority      = 4;
                  candCount++;
               }
            }
         }
      }

      // 5. iFVG: FVG closed through by body during the move
      for(int i = 2; i < nMove - 1; i++)
      {
         bool isFvgBull = (moveRates[i].low > moveRates[i-2].high);
         bool isFvgBear = (moveRates[i].high < moveRates[i-2].low);
         if((isBull && isFvgBear) || (!isBull && isFvgBull))
         {
            double ifvgTop = (isFvgBear ? moveRates[i-2].low : moveRates[i].low);
            double ifvgBot = (isFvgBear ? moveRates[i].high : moveRates[i-2].high);
            if(ifvgTop > ifvgBot)
            {
               bool brokenThrough = false;
               for(int k = i + 1; k < nMove; k++)
               {
                  if(isBull && moveRates[k].close > ifvgTop) { brokenThrough = true; break; }
                  if(!isBull && moveRates[k].close < ifvgBot) { brokenThrough = true; break; }
               }
               if(brokenThrough)
               {
                  bool inPocket = (isBull ? (ifvgTop >= pocketBottom && ifvgBot <= pocketTop) : (ifvgBot <= pocketTop && ifvgTop >= pocketBottom));
                  if(inPocket)
                  {
                     candidates[candCount].type          = "IFVG";
                     candidates[candCount].tf            = mssWinnerTF;
                     candidates[candCount].barTime       = moveRates[i].time;
                     candidates[candCount].topPrice      = ifvgTop;
                     candidates[candCount].bottomPrice   = ifvgBot;
                     candidates[candCount].entryPrice    = (isBull ? ifvgTop : ifvgBot);
                     candidates[candCount].distToMidline = MathAbs(((ifvgTop + ifvgBot) / 2.0) - fib700);
                     candidates[candCount].priority      = 5;
                     candCount++;
                  }
               }
            }
         }
      }
      ArrayResize(candidates, candCount);

      if(candCount == 0)
      {
         rec.status = "NO_PATTERN_IN_POCKET";
         rec.cancelReason = "MSS confirmed but no qualifying pattern found inside 61.8-78.6% pocket";
         return;
      }

      // Selection by Priority (1=OB, 2=FVG, 3=NESTED_FVG, 4=BREAKER, 5=IFVG)
      // If multiple of best priority qualify, pick the one nearest 70.0% midline
      int bestPriority = 999;
      for(int c = 0; c < candCount; c++)
         if(candidates[c].priority < bestPriority) bestPriority = candidates[c].priority;

      int chosenIdx = -1;
      double minMidlineDist = 999999.0;
      for(int c = 0; c < candCount; c++)
      {
         if(candidates[c].priority == bestPriority)
         {
            if(candidates[c].distToMidline < minMidlineDist)
            {
               minMidlineDist = candidates[c].distToMidline;
               chosenIdx = c;
            }
         }
      }

      if(chosenIdx >= 0)
      {
         rec.hasPattern               = true;
         rec.chosenPatternType        = candidates[chosenIdx].type;
         rec.chosenPatternTF          = candidates[chosenIdx].tf;
         rec.chosenPatternBarTime     = candidates[chosenIdx].barTime;
         rec.chosenPatternTop         = candidates[chosenIdx].topPrice;
         rec.chosenPatternBottom      = candidates[chosenIdx].bottomPrice;
         rec.chosenPatternEntryPrice  = candidates[chosenIdx].entryPrice;
         rec.distToMidline700         = candidates[chosenIdx].distToMidline;

         // Step 5: Forward simulation from displacement close time to 24:00 (kzEnd) for Entry Fill or Cancellation
         int startFwdIdx = (mss1MIdx >= 0 ? mss1MIdx + 1 : tapIdx + 1);
         bool entryFilled = false;
         datetime fillTime = 0;
         double fillPrice = 0.0;

         for(int f = startFwdIdx; f < n1M; f++)
         {
            // Check if price closes back beyond sweep extreme before entry
            if(isBull && rates1M[f].close < sweepExtreme)
            {
               rec.status = "CANCELLED_SWEEP_VIOLATED";
               rec.cancelTime = rates1M[f].time;
               rec.cancelPrice = rates1M[f].close;
               rec.cancelReason = "Candle close breached sweep extreme before entry fill";
               return;
            }
            else if(!isBull && rates1M[f].close > sweepExtreme)
            {
               rec.status = "CANCELLED_SWEEP_VIOLATED";
               rec.cancelTime = rates1M[f].time;
               rec.cancelPrice = rates1M[f].close;
               rec.cancelReason = "Candle close breached sweep extreme before entry fill";
               return;
            }

            // Check for entry fill (limit order touched)
            if(isBull && rates1M[f].low <= rec.chosenPatternEntryPrice)
            {
               entryFilled = true;
               fillTime = rates1M[f].time;
               fillPrice = rec.chosenPatternEntryPrice;
               break;
            }
            else if(!isBull && rates1M[f].high >= rec.chosenPatternEntryPrice)
            {
               entryFilled = true;
               fillTime = rates1M[f].time;
               fillPrice = rec.chosenPatternEntryPrice;
               break;
            }
         }

         if(entryFilled)
         {
            rec.isEntryFilled   = true;
            rec.entryFillTime   = fillTime;
            rec.entryFillPrice  = fillPrice;
            rec.status          = "QUALIFIED_SIGNAL";
            rec.cancelReason    = "Signal filled at limit entry price";
         }
         else
         {
            rec.status          = "CANCELLED_TIMEOUT_2400";
            rec.cancelTime      = kzEnd;
            rec.cancelPrice     = rates1M[n1M - 1].close;
            rec.cancelReason    = "Kill zone ended at 24:00 before entry fill";
         }
      }
   }
};
