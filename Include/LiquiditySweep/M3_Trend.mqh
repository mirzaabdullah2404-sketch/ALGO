//+------------------------------------------------------------------+
//|                                                     M3_Trend.mqh |
//|          Session-Based Multi-Asset Liquidity Sweep Strategy v2.3 |
//|       Ported from Python quant_trading_system (M3 Trend Engine)  |
//|                                  Copyright 2026, Quant Developer |
//+------------------------------------------------------------------+
#property copyright "Quant Developer"
#property link      ""
#property strict

#include "Defines.mqh"
#include "Inputs.mqh"

//+------------------------------------------------------------------+
//| M3 Trend Enums matching Python domain.py                         |
//+------------------------------------------------------------------+
enum ENUM_M3_TREND_BIAS
{
   M3_BIAS_UNCLEAR        = 0,
   M3_BIAS_STRONG_BULLISH = 1,
   M3_BIAS_BULLISH        = 2,
   M3_BIAS_NEUTRAL        = 3,
   M3_BIAS_BEARISH        = 4,
   M3_BIAS_STRONG_BEARISH = 5,
   M3_BIAS_BOTTLENECK     = 6
};

enum ENUM_M3_STRUCTURE_EVENT
{
   M3_EVENT_NONE          = 0,
   M3_EVENT_BOS_BULLISH   = 1,
   M3_EVENT_BOS_BEARISH   = 2,
   M3_EVENT_CHOCH_BULLISH = 3,
   M3_EVENT_CHOCH_BEARISH = 4
};

//+------------------------------------------------------------------+
//| Structure result for a single timeframe (2H or 1H)               |
//+------------------------------------------------------------------+
struct M3TimeframeResult
{
   ENUM_TIMEFRAMES           timeframe;
   ENUM_M3_TREND_BIAS        bias;
   ENUM_M3_STRUCTURE_EVENT   latestEvent;
   datetime                  eventTime;
   double                    protectedHigh;
   double                    protectedLow;
   double                    dynamicHigh;
   double                    dynamicLow;
   int                       totalBarsEvaluated;
   bool                      isClear;
};

//+------------------------------------------------------------------+
//| Consolidated HTF Trend result (Waterfall: 2H Primary -> 1H)     |
//+------------------------------------------------------------------+
struct M3WaterfallResult
{
   string                    symbol;
   ENUM_M3_TREND_BIAS        overallBias;
   string                    activeTimeframe; // "2H", "1H_FALLBACK", or "UNCLEAR"
   bool                      isTradeableLong;
   bool                      isTradeableShort;
   double                    confidenceScore;
   string                    notes;
   M3TimeframeResult         h2;
   M3TimeframeResult         h1;
};

//+------------------------------------------------------------------+
//| M3 Trend Analyzer Class                                          |
//+------------------------------------------------------------------+
class CM3TrendAnalyzer
{
private:
   string m_symbol;
   int    m_lookbackBars;
   double m_warmupPct;
   int    m_legMaturityCandles;
   int    m_minLegDistance;

public:
   CM3TrendAnalyzer()
      : m_symbol(""),
        m_lookbackBars(200),
        m_warmupPct(30.0),
        m_legMaturityCandles(5),
        m_minLegDistance(3)
   {
   }

   void Init(string symbol, int lookbackBars = 200, double warmupPct = 30.0, int maturity = 5, int minDistance = 3)
   {
      m_symbol             = symbol;
      m_lookbackBars       = lookbackBars;
      m_warmupPct          = warmupPct;
      m_legMaturityCandles = maturity;
      m_minLegDistance     = minDistance;
   }

   //--- String helpers
   static string BiasToString(ENUM_M3_TREND_BIAS b)
   {
      switch(b)
      {
         case M3_BIAS_STRONG_BULLISH: return "STRONG_BULLISH";
         case M3_BIAS_BULLISH:        return "BULLISH";
         case M3_BIAS_NEUTRAL:        return "NEUTRAL";
         case M3_BIAS_BEARISH:        return "BEARISH";
         case M3_BIAS_STRONG_BEARISH: return "STRONG_BEARISH";
         case M3_BIAS_BOTTLENECK:     return "BOTTLENECK";
         default:                     return "UNCLEAR";
      }
   }

   static string EventToString(ENUM_M3_STRUCTURE_EVENT e)
   {
      switch(e)
      {
         case M3_EVENT_BOS_BULLISH:   return "BOS_BULLISH";
         case M3_EVENT_BOS_BEARISH:   return "BOS_BEARISH";
         case M3_EVENT_CHOCH_BULLISH: return "CHOCH_BULLISH";
         case M3_EVENT_CHOCH_BEARISH: return "CHOCH_BEARISH";
         default:                     return "NONE";
      }
   }

   //--- Evaluate single timeframe (exact match of Python evaluate_single_timeframe)
   bool EvaluateTimeframe(ENUM_TIMEFRAMES tf, datetime evalTime, int lookback, M3TimeframeResult &out)
   {
      out.timeframe          = tf;
      out.bias               = M3_BIAS_UNCLEAR;
      out.latestEvent        = M3_EVENT_NONE;
      out.eventTime          = 0;
      out.protectedHigh      = 0.0;
      out.protectedLow       = 0.0;
      out.dynamicHigh        = 0.0;
      out.dynamicLow         = 0.0;
      out.totalBarsEvaluated = 0;
      out.isClear            = false;

      MqlRates rates[];
      int count = SafeCopyClosedRates(m_symbol, tf, evalTime, lookback, rates);
      if(count < 20)
         return false;

      int n = count;
      out.totalBarsEvaluated = n;

      // State machine variables
      string biasStr   = "UNCLEAR";
      string phaseStr  = "EXTENDING"; // "EXTENDING" or "PULLBACK"
      
      double protected_high = 0.0;
      double protected_low  = 0.0;
      
      double target_high = rates[0].high;
      double target_low  = rates[0].low;
      
      double extreme_price = rates[0].high;
      double swing_anchor  = 0.0;
      bool   has_anchor    = false;
      int    candles_in_leg = 0;
      
      ENUM_M3_STRUCTURE_EVENT latest_event = M3_EVENT_NONE;
      datetime event_time = 0;
      int warmup_period = (int)(n * (m_warmupPct / 100.0));
      int last_break_idx = 0;

      for(int i = 0; i < n; i++)
      {
         double c_high  = rates[i].high;
         double c_low   = rates[i].low;
         double c_close = rates[i].close;
         double c_open  = rates[i].open;

         // 1. Warmup Phase (Initial Alignment)
         if(biasStr == "UNCLEAR")
         {
            if(c_high > target_high) target_high = c_high;
            if(c_low < target_low)   target_low  = c_low;

            if(i >= warmup_period)
            {
               double warm_start = rates[0].close;
               double warm_end   = c_close;
               biasStr = (warm_end >= warm_start ? "BULLISH" : "BEARISH");
               phaseStr = "EXTENDING";
               candles_in_leg = 0;
               last_break_idx = i;

               int startIdx = MathMax(0, i - 15);
               if(biasStr == "BULLISH")
               {
                  double maxH = rates[startIdx].high;
                  double minL = rates[startIdx].low;
                  for(int k = startIdx + 1; k <= i; k++)
                  {
                     if(rates[k].high > maxH) maxH = rates[k].high;
                     if(rates[k].low < minL)  minL = rates[k].low;
                  }
                  target_high   = maxH;
                  extreme_price = target_high;
                  protected_low = minL;
               }
               else
               {
                  double maxH = rates[startIdx].high;
                  double minL = rates[startIdx].low;
                  for(int k = startIdx + 1; k <= i; k++)
                  {
                     if(rates[k].high > maxH) maxH = rates[k].high;
                     if(rates[k].low < minL)  minL = rates[k].low;
                  }
                  target_low     = minL;
                  extreme_price  = target_low;
                  protected_high = maxH;
               }
            }
            continue;
         }

         // 2. BULLISH BIAS STATE MACHINE (EXTENDING vs PULLBACK)
         if(biasStr == "BULLISH")
         {
            if(phaseStr == "EXTENDING")
            {
               candles_in_leg++;
               extreme_price = MathMax(extreme_price, c_high);

               // Leg Maturity & Meaningful Retracement Filter
               if(candles_in_leg >= m_legMaturityCandles && i >= 1 && (c_low < rates[i-1].low && c_close < c_open))
               {
                  phaseStr     = "PULLBACK";
                  swing_anchor = c_low;
                  has_anchor   = true;
               }
               else if(c_high > target_high)
               {
                  target_high = c_high;
               }
            }
            else if(phaseStr == "PULLBACK")
            {
               if(!has_anchor)
               {
                  swing_anchor = c_low;
                  has_anchor   = true;
               }
               else
               {
                  swing_anchor = MathMin(swing_anchor, c_low);
               }

               // Objective Bullish BOS: Body close breaks target_high
               if(c_close > target_high)
               {
                  if((i - last_break_idx) >= m_minLegDistance)
                  {
                     protected_low  = swing_anchor;
                     latest_event   = M3_EVENT_BOS_BULLISH;
                     event_time     = rates[i].time;
                     target_high    = c_high;
                     extreme_price  = c_high;
                     phaseStr       = "EXTENDING";
                     swing_anchor   = 0.0;
                     has_anchor     = false;
                     candles_in_leg = 0;
                     last_break_idx = i;
                  }
                  else
                  {
                     target_high = MathMax(target_high, c_high);
                  }
               }
            }

            // CHOCH BEARISH Reversal: Close falls below protected_low
            if(protected_low > 0.0 && c_close < protected_low)
            {
               biasStr        = "BEARISH";
               latest_event   = M3_EVENT_CHOCH_BEARISH;
               event_time     = rates[i].time;
               protected_high = target_high;
               target_low     = c_low;
               extreme_price  = c_low;
               protected_low  = 0.0;
               phaseStr       = "EXTENDING";
               swing_anchor   = 0.0;
               has_anchor     = false;
               candles_in_leg = 0;
               last_break_idx = i;
            }
            else if(phaseStr == "EXTENDING" && c_close > target_high)
            {
               if((i - last_break_idx) >= m_minLegDistance)
               {
                  latest_event   = M3_EVENT_BOS_BULLISH;
                  event_time     = rates[i].time;
                  target_high    = c_high;
                  extreme_price  = c_high;
                  candles_in_leg = 0;
                  last_break_idx = i;
               }
            }
         }

         // 3. BEARISH BIAS STATE MACHINE (EXTENDING vs PULLBACK)
         else if(biasStr == "BEARISH")
         {
            if(phaseStr == "EXTENDING")
            {
               candles_in_leg++;
               extreme_price = MathMin(extreme_price, c_low);

               // Leg Maturity & Meaningful Retracement Filter
               if(candles_in_leg >= m_legMaturityCandles && i >= 1 && (c_high > rates[i-1].high && c_close > c_open))
               {
                  phaseStr     = "PULLBACK";
                  swing_anchor = c_high;
                  has_anchor   = true;
               }
               else if(c_low < target_low)
               {
                  target_low = c_low;
               }
            }
            else if(phaseStr == "PULLBACK")
            {
               if(!has_anchor)
               {
                  swing_anchor = c_high;
                  has_anchor   = true;
               }
               else
               {
                  swing_anchor = MathMax(swing_anchor, c_high);
               }

               // Objective Bearish BOS: Body close breaks target_low
               if(c_close < target_low)
               {
                  if((i - last_break_idx) >= m_minLegDistance)
                  {
                     protected_high = swing_anchor;
                     latest_event   = M3_EVENT_BOS_BEARISH;
                     event_time     = rates[i].time;
                     target_low     = c_low;
                     extreme_price  = c_low;
                     phaseStr       = "EXTENDING";
                     swing_anchor   = 0.0;
                     has_anchor     = false;
                     candles_in_leg = 0;
                     last_break_idx = i;
                  }
                  else
                  {
                     target_low = MathMin(target_low, c_low);
                  }
               }
            }

            // CHOCH BULLISH Reversal: Close rises above protected_high
            if(protected_high > 0.0 && c_close > protected_high)
            {
               biasStr        = "BULLISH";
               latest_event   = M3_EVENT_CHOCH_BULLISH;
               event_time     = rates[i].time;
               protected_low  = target_low;
               target_high    = c_high;
               extreme_price  = c_high;
               protected_high = 0.0;
               phaseStr       = "EXTENDING";
               swing_anchor   = 0.0;
               has_anchor     = false;
               candles_in_leg = 0;
               last_break_idx = i;
            }
            else if(phaseStr == "EXTENDING" && c_close < target_low)
            {
               if((i - last_break_idx) >= m_minLegDistance)
               {
                  latest_event   = M3_EVENT_BOS_BEARISH;
                  event_time     = rates[i].time;
                  target_low     = c_low;
                  extreme_price  = c_low;
                  candles_in_leg = 0;
                  last_break_idx = i;
               }
            }
         }
      }

      out.bias          = (biasStr == "BULLISH" ? M3_BIAS_BULLISH : (biasStr == "BEARISH" ? M3_BIAS_BEARISH : M3_BIAS_UNCLEAR));
      out.latestEvent   = latest_event;
      out.eventTime     = event_time;
      out.protectedHigh = (out.bias == M3_BIAS_BEARISH ? protected_high : 0.0);
      out.protectedLow  = (out.bias == M3_BIAS_BULLISH ? protected_low : 0.0);
      out.dynamicHigh   = (out.bias == M3_BIAS_BULLISH ? target_high : 0.0);
      out.dynamicLow    = (out.bias == M3_BIAS_BEARISH ? target_low : 0.0);
      out.isClear       = (out.bias != M3_BIAS_UNCLEAR);

      return true;
   }

   //--- Waterfall Pipeline (2H Primary -> 1H Fallback)
   bool EvaluateWaterfall(datetime evalTime, M3WaterfallResult &res)
   {
      res.symbol           = m_symbol;
      res.overallBias      = M3_BIAS_UNCLEAR;
      res.activeTimeframe  = "UNCLEAR";
      res.isTradeableLong  = false;
      res.isTradeableShort = false;
      res.confidenceScore  = 0.0;
      res.notes            = "";

      // 1. Evaluate 2H
      EvaluateTimeframe(PERIOD_H2, evalTime, m_lookbackBars, res.h2);

      // 2. Evaluate 1H
      EvaluateTimeframe(PERIOD_H1, evalTime, m_lookbackBars, res.h1);

      // Waterfall evaluation matching Python DirectionalBiasFilter::evaluate_waterfall
      if(res.h2.isClear && res.h2.bias != M3_BIAS_UNCLEAR && res.h2.bias != M3_BIAS_NEUTRAL && res.h2.latestEvent != M3_EVENT_NONE)
      {
         if(res.h2.bias == M3_BIAS_BULLISH || res.h2.bias == M3_BIAS_STRONG_BULLISH)
         {
            if(res.h1.bias == M3_BIAS_BULLISH || res.h1.bias == M3_BIAS_STRONG_BULLISH)
            {
               res.overallBias      = M3_BIAS_STRONG_BULLISH;
               res.activeTimeframe  = "2H";
               res.isTradeableLong  = true;
               res.confidenceScore  = 90.0;
               res.notes            = "2H Primary Bullish locked with 1H Confluence. Longs Approved.";
               return true;
            }
            else if(res.h1.latestEvent == M3_EVENT_CHOCH_BEARISH)
            {
               res.overallBias      = M3_BIAS_NEUTRAL;
               res.activeTimeframe  = "2H";
               res.confidenceScore  = 50.0;
               res.notes            = "Warning: 1H Bearish CHOCH against 2H Bullish macro break. Trading Paused.";
               return true;
            }
            else
            {
               res.overallBias      = M3_BIAS_BULLISH;
               res.activeTimeframe  = "2H";
               res.isTradeableLong  = true;
               res.confidenceScore  = 85.0;
               res.notes            = "2H Primary Bullish locked. Longs Approved.";
               return true;
            }
         }
         else if(res.h2.bias == M3_BIAS_BEARISH || res.h2.bias == M3_BIAS_STRONG_BEARISH)
         {
            if(res.h1.bias == M3_BIAS_BEARISH || res.h1.bias == M3_BIAS_STRONG_BEARISH)
            {
               res.overallBias      = M3_BIAS_STRONG_BEARISH;
               res.activeTimeframe  = "2H";
               res.isTradeableShort = true;
               res.confidenceScore  = 90.0;
               res.notes            = "2H Primary Bearish locked with 1H Confluence. Shorts Approved.";
               return true;
            }
            else if(res.h1.latestEvent == M3_EVENT_CHOCH_BULLISH)
            {
               res.overallBias      = M3_BIAS_NEUTRAL;
               res.activeTimeframe  = "2H";
               res.confidenceScore  = 50.0;
               res.notes            = "Warning: 1H Bullish CHOCH against 2H Bearish macro break. Trading Paused.";
               return true;
            }
            else
            {
               res.overallBias      = M3_BIAS_BEARISH;
               res.activeTimeframe  = "2H";
               res.isTradeableShort = true;
               res.confidenceScore  = 85.0;
               res.notes            = "2H Primary Bearish locked. Shorts Approved.";
               return true;
            }
         }
      }

      // Fallback to 1H if 2H is unclear
      if(res.h1.isClear && res.h1.bias != M3_BIAS_UNCLEAR && res.h1.bias != M3_BIAS_NEUTRAL && res.h1.latestEvent != M3_EVENT_NONE)
      {
         if(res.h1.bias == M3_BIAS_BULLISH || res.h1.bias == M3_BIAS_STRONG_BULLISH)
         {
            res.overallBias      = M3_BIAS_BULLISH;
            res.activeTimeframe  = "1H_FALLBACK";
            res.isTradeableLong  = true;
            res.confidenceScore  = 70.0;
            res.notes            = "2H Unclear -> 1H Fallback Bullish locked. Longs authorized.";
            return true;
         }
         else if(res.h1.bias == M3_BIAS_BEARISH || res.h1.bias == M3_BIAS_STRONG_BEARISH)
         {
            res.overallBias      = M3_BIAS_BEARISH;
            res.activeTimeframe  = "1H_FALLBACK";
            res.isTradeableShort = true;
            res.confidenceScore  = 70.0;
            res.notes            = "2H Unclear -> 1H Fallback Bearish locked. Shorts authorized.";
            return true;
         }
      }

      res.overallBias     = M3_BIAS_UNCLEAR;
      res.activeTimeframe = "UNCLEAR";
      res.confidenceScore = 0.0;
      res.notes           = "2H and 1H Macro structure unclear. Trading Disabled.";
      return false;
   }
};
