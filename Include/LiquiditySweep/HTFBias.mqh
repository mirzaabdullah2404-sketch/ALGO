//+------------------------------------------------------------------+
//|                                                      HTFBias.mqh |
//|          Session-Based Multi-Asset Liquidity Sweep Strategy v2.1 |
//|                                  Copyright 2026, Quant Developer |
//+------------------------------------------------------------------+
#property copyright "Quant Developer"
#property link      ""
#property strict

#include "Defines.mqh"
#include "Inputs.mqh"

//+------------------------------------------------------------------+
//| HTF Bias Detector Class                                          |
//+------------------------------------------------------------------+
class CHTF_Bias
{
private:
   string          m_symbol;
   ENUM_HTF_BIAS   m_currentBias;
   string          m_biasReason;
   ENUM_TIMEFRAMES m_decidingTimeframe;

public:
   CHTF_Bias() : m_symbol(""), m_currentBias(BIAS_NONE), m_biasReason("Uninitialized"), m_decidingTimeframe(PERIOD_CURRENT) {}

   void Init(string symbol)
   {
      m_symbol            = symbol;
      m_currentBias       = BIAS_NONE;
      m_biasReason        = "Initialized, pending evaluation";
      m_decidingTimeframe = PERIOD_CURRENT;
   }

   ENUM_HTF_BIAS   GetBias() const             { return m_currentBias; }
   string          GetReason() const           { return m_biasReason; }
   ENUM_TIMEFRAMES GetDecidingTimeframe() const { return m_decidingTimeframe; }

   //--- Evaluate HTF Bias using H2 first, falling back to H1 if H2 is unclear
   ENUM_HTF_BIAS Evaluate(datetime evaluationServerTime)
   {
      m_currentBias       = BIAS_NONE;
      m_biasReason        = "";
      m_decidingTimeframe = PERIOD_CURRENT;

      // 1. Try 2H timeframe first (M4 rule)
      int h2Bars = InpBiasLookbackDays * 12; // 5 days * 12 H2 bars/day = 60 bars
      string h2Reason = "";
      ENUM_HTF_BIAS h2Bias = AnalyzeTimeframe(PERIOD_H2, h2Bars, evaluationServerTime, h2Reason);

      if(h2Bias != BIAS_NONE)
      {
         m_currentBias       = h2Bias;
         m_decidingTimeframe = PERIOD_H2;
         m_biasReason        = StringFormat("H2 Confirmed: %s", h2Reason);
         return m_currentBias;
      }

      // 2. Fall back to 1H timeframe if 2H is unclear (M4 rule)
      int h1Bars = InpBiasLookbackDays * 24; // 5 days * 24 H1 bars/day = 120 bars
      string h1Reason = "";
      ENUM_HTF_BIAS h1Bias = AnalyzeTimeframe(PERIOD_H1, h1Bars, evaluationServerTime, h1Reason);

      if(h1Bias != BIAS_NONE)
      {
         m_currentBias       = h1Bias;
         m_decidingTimeframe = PERIOD_H1;
         m_biasReason        = StringFormat("H2 Unclear (%s) -> H1 Confirmed: %s", h2Reason, h1Reason);
         return m_currentBias;
      }

      // Both unclear -> No trade for that symbol
      m_currentBias       = BIAS_NONE;
      m_decidingTimeframe = PERIOD_CURRENT;
      m_biasReason        = StringFormat("Both H2 and H1 Unclear (H2: %s | H1: %s) -> NO TRADE", h2Reason, h1Reason);
      return BIAS_NONE;
   }

private:
   //--- Analyze a specific timeframe for 2 consecutive structure breaks
   ENUM_HTF_BIAS AnalyzeTimeframe(ENUM_TIMEFRAMES tf, int maxBars, datetime evalTime, string &outReason)
   {
      MqlRates rates[];
      ArraySetAsSeries(rates, true); // 0 is most recent completed bar
      
      // Copy completed bars before evaluation time
      int copied = CopyRates(m_symbol, tf, evalTime, maxBars + 10, rates);
      if(copied < 20)
      {
         outReason = "Insufficient bar data";
         return BIAS_NONE;
      }

      // 1. Find all swing highs and swing lows (2 bars on each side)
      // Swings use completed bars: bar i checked against i+1, i+2, i-1, i-2
      SwingPoint swings[];
      int swingCount = 0;
      ArrayResize(swings, copied);

      // Loop from oldest to newest (leaving 2 bars margin on edges)
      // Since rates is series (0 = newest, copied-1 = oldest):
      // older bars have higher indices.
      for(int i = copied - 3; i >= 2; i--)
      {
         // Swing High check
         if(rates[i].high > rates[i+1].high && rates[i].high > rates[i+2].high &&
            rates[i].high > rates[i-1].high && rates[i].high > rates[i-2].high)
         {
            swings[swingCount].time     = rates[i].time;
            swings[swingCount].price    = rates[i].high;
            swings[swingCount].isHigh   = true;
            swings[swingCount].barShift = i;
            swingCount++;
         }
         // Swing Low check
         else if(rates[i].low < rates[i+1].low && rates[i].low < rates[i+2].low &&
                 rates[i].low < rates[i-1].low && rates[i].low < rates[i-2].low)
         {
            swings[swingCount].time     = rates[i].time;
            swings[swingCount].price    = rates[i].low;
            swings[swingCount].isHigh   = false;
            swings[swingCount].barShift = i;
            swingCount++;
         }
      }

      if(swingCount < 2)
      {
         outReason = "Less than 2 swing points found";
         return BIAS_NONE;
      }

      ArrayResize(swings, swingCount);

      // 2. Identify structure breaks (candle CLOSE beyond prior opposing swing)
      // We scan chronologically through bars to detect closes through active swings
      StructureBreak breaks[];
      int breakCount = 0;
      ArrayResize(breaks, copied);

      // Keep track of the active swing high and swing low in effect
      double activeSwingHighPrice = 0.0;
      datetime activeSwingHighTime = 0;
      double activeSwingLowPrice = 0.0;
      datetime activeSwingLowTime = 0;

      // Scan bars from oldest (copied-3) down to bar 1 (completed bar)
      int nextSwingIdx = 0;
      for(int b = copied - 3; b >= 1; b--)
      {
         datetime barTime = rates[b].time;

         // Register swings that became confirmed at or before this bar
         // A swing at bar i is confirmed at bar i-2
         while(nextSwingIdx < swingCount && (swings[nextSwingIdx].barShift - 2) >= b)
         {
            if(swings[nextSwingIdx].isHigh)
            {
               activeSwingHighPrice = swings[nextSwingIdx].price;
               activeSwingHighTime  = swings[nextSwingIdx].time;
            }
            else
            {
               activeSwingLowPrice  = swings[nextSwingIdx].price;
               activeSwingLowTime   = swings[nextSwingIdx].time;
            }
            nextSwingIdx++;
         }

         // Check for Bullish break: Candle CLOSE above active swing high
         if(activeSwingHighPrice > 0.0 && rates[b].close > activeSwingHighPrice)
         {
            breaks[breakCount].breakTime  = barTime;
            breaks[breakCount].breakPrice = rates[b].close;
            breaks[breakCount].isBullish  = true;
            breaks[breakCount].breakType  = BREAK_BOS;
            breaks[breakCount].swingPrice = activeSwingHighPrice;
            breaks[breakCount].swingTime  = activeSwingHighTime;
            breakCount++;

            // Reset active high once broken so the same high doesn't trigger multiple breaks
            activeSwingHighPrice = 0.0;
         }

         // Check for Bearish break: Candle CLOSE below active swing low
         if(activeSwingLowPrice > 0.0 && rates[b].close < activeSwingLowPrice)
         {
            breaks[breakCount].breakTime  = barTime;
            breaks[breakCount].breakPrice = rates[b].close;
            breaks[breakCount].isBullish  = false;
            breaks[breakCount].breakType  = BREAK_BOS;
            breaks[breakCount].swingPrice = activeSwingLowPrice;
            breaks[breakCount].swingTime  = activeSwingLowTime;
            breakCount++;

            // Reset active low once broken
            activeSwingLowPrice = 0.0;
         }
      }

      if(breakCount < 2)
      {
         outReason = StringFormat("Found %d structure breaks (minimum 2 required)", breakCount);
         return BIAS_NONE;
      }

      ArrayResize(breaks, breakCount);

      // 3. Check the last 2 structure breaks (must be in the same direction with NO opposite break between)
      StructureBreak lastBreak   = breaks[breakCount - 1];
      StructureBreak secondLast  = breaks[breakCount - 2];

      if(lastBreak.isBullish && secondLast.isBullish)
      {
         outReason = StringFormat("2 consecutive bullish breaks (at %s and %s)",
                                  TimeToString(secondLast.breakTime, TIME_DATE|TIME_MINUTES),
                                  TimeToString(lastBreak.breakTime, TIME_DATE|TIME_MINUTES));
         return BIAS_BULLISH;
      }
      else if(!lastBreak.isBullish && !secondLast.isBullish)
      {
         outReason = StringFormat("2 consecutive bearish breaks (at %s and %s)",
                                  TimeToString(secondLast.breakTime, TIME_DATE|TIME_MINUTES),
                                  TimeToString(lastBreak.breakTime, TIME_DATE|TIME_MINUTES));
         return BIAS_BEARISH;
      }
      else
      {
         outReason = StringFormat("Opposing breaks: Second last was %s, Last was %s",
                                  secondLast.isBullish ? "Bullish" : "Bearish",
                                  lastBreak.isBullish ? "Bullish" : "Bearish");
         return BIAS_NONE;
      }
   }
};
