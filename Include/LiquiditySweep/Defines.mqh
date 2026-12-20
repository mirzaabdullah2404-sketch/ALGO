//+------------------------------------------------------------------+
//|                                                      Defines.mqh |
//|          Session-Based Multi-Asset Liquidity Sweep Strategy v2.1 |
//|                                  Copyright 2026, Quant Developer |
//+------------------------------------------------------------------+
#property copyright "Quant Developer"
#property link      ""
#property strict

//+------------------------------------------------------------------+
//| Per-Symbol State Machine States                                  |
//+------------------------------------------------------------------+
enum ENUM_SYMBOL_STATE
{
   STATE_WAIT_ASIAN       = 0, // Waiting for Asian session window (20:00 - 00:00 NY)
   STATE_RANGE_LOCKED     = 1, // Asian range locked at 00:00 NY, awaiting HTF bias evaluation
   STATE_BIAS_SET         = 2, // HTF bias determined, awaiting Kill Zone open (02:00 NY) & HTF zones mapping
   STATE_WAIT_ZONE_TAP    = 3, // In Kill Zone (02:00 - 17:00 NY), monitoring tick-by-tick for HTF zone tap
   STATE_WAIT_MSS         = 4, // Zone tapped, monitoring 5M/1M for MSS and displacement
   STATE_WAIT_ENTRY_FILL  = 5, // MSS confirmed, LTF Fib drawn, entry limit order placed, waiting fill
   STATE_MANAGING_TRADE   = 6, // Trade filled, monitoring targets (1:2 R:R partial, 1:3 runner), BE stop
   STATE_DONE_FOR_DAY     = 7  // Session complete, cancelled, max trades reached, or stopped out
};

//+------------------------------------------------------------------+
//| HTF Bias Direction                                               |
//+------------------------------------------------------------------+
enum ENUM_HTF_BIAS
{
   BIAS_NONE    = 0, // Unclear / no trade
   BIAS_BULLISH = 1, // Longs only (look for sweeps below Asian Low into discount zones)
   BIAS_BEARISH = 2  // Shorts only (look for sweeps above Asian High into premium zones)
};

//+------------------------------------------------------------------+
//| Zone Types (HTF and LTF)                                         |
//+------------------------------------------------------------------+
enum ENUM_ZONE_TYPE
{
   ZONE_NONE         = 0,
   ZONE_ORDER_BLOCK  = 1, // Priority 1: Last opposing candle before displacement
   ZONE_FVG          = 2, // Priority 2: 3-candle Fair Value Gap
   ZONE_NESTED_FVG   = 3, // Priority 3: FVG inside larger FVG or OB
   ZONE_BREAKER      = 4, // Priority 4: Failed OB closed through, entered on retest
   ZONE_IFVG         = 5, // Priority 5: Inversion FVG closed through, entered on retest
   ZONE_BPR          = 6  // HTF only: Balanced Price Range (bullish & bearish FVG overlap)
};

//+------------------------------------------------------------------+
//| Structure Break Type                                             |
//+------------------------------------------------------------------+
enum ENUM_BREAK_TYPE
{
   BREAK_NONE = 0,
   BREAK_MSS  = 1, // Market Structure Shift (trend reversal)
   BREAK_BOS  = 2  // Break of Structure (trend continuation)
};

//+------------------------------------------------------------------+
//| Asian Range Data Structure                                       |
//+------------------------------------------------------------------+
struct AsianRangeData
{
   datetime startTimeNY;        // 20:00 NY
   datetime endTimeNY;          // 00:00 NY
   datetime startTimeServer;    // Server time equivalent
   datetime endTimeServer;      // Server time equivalent
   double   high;               // Highest wick of 15M candles
   double   low;                // Lowest wick of 15M candles
   double   rangePoints;        // High - Low in points
   double   rangePips;          // High - Low in pips
   bool     isForming;          // Currently inside 20:00 - 00:00 NY
   bool     isLocked;           // Locked at 00:00 NY
   bool     isValid;            // Fits within min/max Asian range
   string   skipReason;         // If not valid, reason why
};

//+------------------------------------------------------------------+
//| HTF Major Swing Leg (for Fib Pocket calculation)                 |
//+------------------------------------------------------------------+
struct HTFFibLeg
{
   double   swingLow;           // Price of major swing low (Origin for Bullish, Exhaustion for Bearish)
   double   swingHigh;          // Price of major swing high (Exhaustion for Bullish, Origin for Bearish)
   datetime lowTime;            // Time of swing low
   datetime highTime;           // Time of swing high
   bool     isBullishLeg;       // True = Low was first, High later (up move)
   double   fib236;             // 23.6% shallow pullback
   double   fib382;             // 38.2% retracement
   double   eq500;              // 50.0% Equilibrium
   double   fib618;             // 61.8% Golden ratio entry
   double   fib650;             // 65.0% Golden pocket boundary (Module 4.1)
   double   ote705;             // 70.5% Optimal Trade Entry (OTE)
   double   fib786;             // 78.6% Deep retracement floor
   double   pocketTop;          // Upper boundary of Golden Pocket [61.8% - 65.0%]
   double   pocketBottom;       // Lower boundary of Golden Pocket [61.8% - 65.0%]
   bool     isValid;            // Met swing rules and not invalidated
};

//+------------------------------------------------------------------+
//| HTF Mapped Zone                                                  |
//+------------------------------------------------------------------+
struct HTFZone
{
   int             id;
   ENUM_ZONE_TYPE  type;
   ENUM_TIMEFRAMES timeframe;    // PERIOD_H2 or PERIOD_H1 (Spec v2.2)
   datetime        barTime;      // Creation candle time
   double          upperPrice;   // Top of zone
   double          lowerPrice;   // Bottom of zone
   bool            isBullish;    // Long zone (below Asian low) or short zone (above Asian high)
   bool            inFibPocket;  // Meets Fib pocket criteria
   bool            isTapped;     // Has price touched this zone?
   datetime        tapTime;      // Time of first tap
   double          tapPrice;     // Price at tap
};

//--- Helper function to stringify timeframe
inline string TimeframeToString(ENUM_TIMEFRAMES tf)
{
   if(tf == PERIOD_H2)  return "2H";
   if(tf == PERIOD_H1)  return "1H";
   if(tf == PERIOD_H4)  return "4H";
   if(tf == PERIOD_D1)  return "D1";
   if(tf == PERIOD_M15) return "15M";
   if(tf == PERIOD_M5)  return "5M";
   if(tf == PERIOD_M1)  return "1M";
   return EnumToString(tf);
}

//--- Helper function to stringify zone type
inline string ZoneTypeToString(ENUM_ZONE_TYPE type)
{
   switch(type)
   {
      case ZONE_ORDER_BLOCK: return "Order Block";
      case ZONE_FVG:         return "FVG";
      case ZONE_BPR:         return "BPR";
      case ZONE_BREAKER:     return "Breaker";
      case ZONE_IFVG:        return "iFVG";
      case ZONE_NESTED_FVG:  return "Nested FVG";
      default:               return "Unknown";
   }
}

//+------------------------------------------------------------------+
//| Raw Zone Audit Record (for diagnostics & audit logs)             |
//+------------------------------------------------------------------+
struct RawZoneAuditRecord
{
   int             id;
   ENUM_ZONE_TYPE  type;
   ENUM_TIMEFRAMES timeframe;    // PERIOD_H2 or PERIOD_H1
   datetime        barTime;
   double          upperPrice;
   double          lowerPrice;
   double          sizePips;
   bool            isBullish;
   bool            isMitigated;
   bool            passDirection;
   bool            passAsian;
   bool            passFibEntire;
   bool            passFibProximal;
   bool            passFibOverlap;
   string          rejectionReason;
};

//+------------------------------------------------------------------+
//| Swing Point Structure                                            |
//+------------------------------------------------------------------+
struct SwingPoint
{
   datetime time;
   double   price;
   bool     isHigh;              // true = Swing High, false = Swing Low
   int      barShift;
};

//+------------------------------------------------------------------+
//| Structure Break Record                                           |
//+------------------------------------------------------------------+
struct StructureBreak
{
   datetime        breakTime;
   double          breakPrice;
   bool            isBullish;    // true = broke above swing high; false = broke below swing low
   ENUM_BREAK_TYPE breakType;
   double          swingPrice;
   datetime        swingTime;
};

//+------------------------------------------------------------------+
//| Per-Symbol Specification Configuration                           |
//+------------------------------------------------------------------+
struct SymbolConfig
{
   string symbol;
   string baseCurrency;
   string quoteCurrency;
   string equityGroup;           // "USD-EQUITY" for US30, NAS100, SPX500, or ""
   double pipSize;               // Value of 1 pip in price (e.g. 0.0001 or 0.01)
   double pointSize;             // Value of _Point
   int    digits;
   double minFVGPoints;          // Minimum size of FVG in points
   double stopBufferPoints;      // Buffer added beyond zone far edge (e.g. 10 pips on EURUSD)
   double minStopPoints;         // Minimum allowable stop distance
   double maxStopPoints;         // Maximum allowable stop distance
   double minAsianRangePoints;   // Minimum acceptable Asian range
   double maxAsianRangePoints;   // Maximum acceptable Asian range
   double maxSpreadPoints;       // Maximum spread allowed
   bool   isForex;
   bool   isMetal;
   bool   isEnergy;
   bool   isIndex;
   bool   isTradeDisabled;      // True if broker trade mode is DISABLED (quotes/analysis only)
   long   tradeMode;            // SYMBOL_TRADE_MODE (0=Disabled, 1=LongOnly, 2=ShortOnly, 3=CloseOnly, 4=Full)
};

//+------------------------------------------------------------------+
//| Safe Historical Closed Rates Copier (Live & Historical Tester)   |
//+------------------------------------------------------------------+
inline int SafeCopyClosedRates(string sym, ENUM_TIMEFRAMES tf, datetime evalTime, int lookback, MqlRates &outRates[])
{
   ArrayFree(outRates);
   ArraySetAsSeries(outRates, false);

   datetime targetTime = (evalTime > 0 ? evalTime : TimeCurrent());
   datetime stopTime   = targetTime - 1;

   int sec = PeriodSeconds(tf);
   if(sec <= 0) sec = 3600;
   // Ensure lookback margin across weekends/holidays (3.5x lookback)
   datetime startTime = stopTime - (datetime)(lookback * 3.5 * sec);

   MqlRates temp[];
   ArraySetAsSeries(temp, false);
   int copied = CopyRates(sym, tf, startTime, stopTime, temp);
   if(copied <= 0)
   {
      // Fallback: try shift-based CopyRates if date range returned 0
      copied = CopyRates(sym, tf, 1, lookback, temp);
      if(copied <= 0) return 0;
   }

   int startIdx = (copied > lookback ? copied - lookback : 0);
   int finalCount = copied - startIdx;
   ArrayResize(outRates, finalCount);
   for(int i = 0; i < finalCount; i++)
   {
      outRates[i] = temp[startIdx + i];
   }
   return finalCount;
}
