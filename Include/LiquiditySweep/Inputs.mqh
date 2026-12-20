//+------------------------------------------------------------------+
//|                                                       Inputs.mqh |
//|          Session-Based Multi-Asset Liquidity Sweep Strategy v2.1 |
//|                                  Copyright 2026, Quant Developer |
//+------------------------------------------------------------------+
#property copyright "Quant Developer"
#property link      ""
#property strict

//+------------------------------------------------------------------+
//| Fib Pocket Filter Mode & Timeframe Enums                         |
//+------------------------------------------------------------------+
enum ENUM_FIB_FILTER_MODE
{
   FIB_FILTER_ENTIRE_INSIDE       = 0, // Entire zone (both edges) must sit inside pocket (Strict Specification)
   FIB_FILTER_PROXIMAL_IN_POCKET  = 1, // Proximal (entry) edge of zone lies inside pocket
   FIB_FILTER_OVERLAP             = 2  // Zone overlaps the 61.8%-78.6% pocket
};

enum ENUM_HTF_FIB_LEG_TF
{
   FIB_LEG_1H                     = 0, // 1 Hour (Default)
   FIB_LEG_2H                     = 1  // 2 Hours
};

//+------------------------------------------------------------------+
//| INPUT PARAMETERS                                                 |
//+------------------------------------------------------------------+

//--- Live Trading Safety
input group "=== SAFETY CONTROLS ==="
input bool     AllowLiveTrading          = false;    // Allow Live Trading (Safety Lock: Demo/Backtest only by default)
input bool     InpOverrideTimeCheck      = false;    // Override Time Sync Check (Demo/Live Mismatch Safety Override)

//--- Symbols Configuration & Aliases
input group "=== SYMBOLS UNIVERSE & ALIASES ==="
input string   InpSymbols                = "EURUSD,GBPUSD,USDJPY,AUDUSD,USDCAD,USDCHF,NZDUSD,EURJPY,GBPJPY,XAUUSD"; // Monitored Symbols (10 Pairs Universe)
input string   InpSymbolAliases          = "NAS100=USTEC,SPX500=US500,GER40=DE40,USOIL=WTI,UKOIL=BRN,XNGUSD=NG"; // Broker Symbol Aliases

//--- Time & Session Parameters (All in New York Time)
input group "=== TIME & SESSION (NEW YORK TIME) ==="
input int      InpServerMinusNY_Hours    = 7;        // Broker Server Time minus NY Time (Hours, constant 7 for NY close brokers)
input int      InpAsianStartNYHour       = 20;       // Asian Session Start Hour NY (20:00 NY)
input int      InpAsianStartNYMin        = 0;        // Asian Session Start Minute NY
input int      InpAsianEndNYHour         = 0;        // Asian Session Lock Hour NY (00:00 NY)
input int      InpAsianEndNYMin          = 0;        // Asian Session Lock Minute NY
input int      InpKillZoneStartNYHour    = 2;        // Kill Zone / Monitor Start Hour NY (02:00 NY)
input int      InpKillZoneStartNYMin     = 0;        // Kill Zone / Monitor Start Minute NY
input int      InpMonitoringEndNYHour    = 17;       // Monitoring End / Cancel Unfilled NY Hour (17:00 NY)
input int      InpMonitoringEndNYMin     = 0;        // Monitoring End / Cancel Unfilled NY Minute
input int      InpDailyResetNYHour       = 20;       // Daily Reset Hour NY (20:00 NY)
input int      InpDailyResetNYMin        = 0;        // Daily Reset Minute NY

//--- Asian Range Quality Filters
input group "=== ASIAN RANGE FILTERS ==="
input bool     InpFilterAsianRange       = false;    // Filter by Min/Max Asian Range Size (Default: False)
input bool     InpRequireFullAsianBars   = true;     // Require full 16/16 15M bars for Asian session market-open check

//--- HTF Bias & Structure Parameters
input group "=== HTF BIAS & STRUCTURE ==="
input int      InpBiasLookbackDays       = 5;        // Bias Structure Lookback (Trading Days, approx 60 H2 bars)
input int      InpSwingBarsPerSide       = 2;        // Swings lookback bars per side (M7 / M4)
input int      InpMajorSwingBarsPerSide  = 5;        // Major 1H Swing bars per side (M5 Fib Leg)
input double   InpMajorSwingMinATRFactor = 2.0;      // Major 1H Swing Min Height (Multiples of ATR 14)
input int      InpMajorSwingATRPeriod    = 14;       // ATR Period for Major Swing validation
input int      InpMaxActivePOIs          = 2;        // Max Closest Active POIs per Symbol (Default: 2 closest outside Asian Range)

//--- Fibonacci Retracement Pocket (Module 4.1 Institutional Ratios)
input group "=== FIBONACCI POCKET (MODULE 4.1) ==="
input double   InpFibGoldenRatio         = 61.8;     // Golden Ratio Entry (%)
input double   InpFibGoldenPocketBound   = 65.0;     // Golden Pocket Boundary (%) -> Golden Pocket [61.8% - 65.0%]
input double   InpFibOTE                 = 70.5;     // Optimal Trade Entry (OTE) (%)
input double   InpFibDeepFloor           = 78.6;     // Deep Retracement Floor (%)
input double   InpFibEquilibrium         = 50.0;     // Equilibrium Midpoint (%)
input ENUM_HTF_FIB_LEG_TF  InpHTFFibLegTF            = FIB_LEG_1H;               // HTF Fib Leg Timeframe (1H or 2H only)
input ENUM_FIB_FILTER_MODE InpHTFZoneFibFilterMode   = FIB_FILTER_ENTIRE_INSIDE; // HTF Zone Fib Pocket Filter Mode (Default: Entire Inside)

//--- LTF MSS & Displacement Parameters (M7)
input group "=== MSS & DISPLACEMENT ==="
input bool     InpRequireMSSDisplacement = false;    // Require Displacement for MSS (false = candle body close is sufficient)
input double   InpDisplacementMultiplier = 1.5;      // Displacement Body vs Average Lookback Body
input int      InpDisplacementLookback   = 14;       // Lookback bars for average candle body
input double   InpDisplacementBodyRatio  = 0.60;     // Minimum Body-to-Total-Range Ratio (60%)

//--- Risk Management & Trade Limits (M10)
input group "=== RISK & TRADE LIMITS ==="
input double   InpRiskPercent            = 1.0;      // Risk per Trade (% of Account Balance)
input bool     InpAllowMinLotFloor       = true;     // Small Account Floor: Allow broker min lot (0.01) if 1% is below min lot
input int      InpMaxDailyTradesTotal    = 4;        // Hard Ceiling: Max Trades Per Day Across All Symbols
input double   InpMaxTotalOpenRisk       = 3.0;      // Max Total Open Risk (% of Account Balance)
input int      InpMaxCurrencyExposure    = 2;        // Max Open Trades with Same Currency Exposure
input double   InpMaxSpreadToStopPercent = 12.0;     // Max Spread as % of Stop Loss Distance

//--- Targets & Trade Management (M11)
input group "=== TARGETS & TRADE MANAGEMENT ==="
input double   InpPartialClosePercent    = 75.0;     // Partial Close Size at TP1 (%)
input double   InpTP1_RR                 = 1.0;      // TP1 Risk:Reward Ratio (Closes 75% & moves Stop to BE)
input double   InpTP2_RR                 = 2.0;      // TP2 Risk:Reward Ratio (Closes remaining 25% position)

//--- Diagnostics & Panel
input group "=== DIAGNOSTICS & PANEL ==="
input int      InpTimerIntervalMs        = 200;      // Multi-Symbol Polling Interval (Milliseconds)
input bool     InpLogToCSV               = true;     // Enable CSV Logging per Symbol
input bool     InpShowChartPanel         = true;     // Show On-Chart Diagnostic Dashboard
input ulong    InpMagicNumber            = 20261108; // Magic Number for Orders
