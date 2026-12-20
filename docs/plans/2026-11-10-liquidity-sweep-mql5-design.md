# Session-Based Multi-Asset Liquidity Sweep Strategy (v2.4)
## MQL5 Algorithmic Architecture & System Design Document

**Date:** 2026-11-10  
**Status:** Approved by User  
**Target Platform:** MetaTrader 5 (MQL5)  
**Execution Paradigm:** Centralized Multi-Symbol Chart EA with High-Resolution Polling

---

## 1. Executive Summary & Core Rules

This document specifies the complete production-grade MQL5 architecture for the **Session-Based Multi-Asset Liquidity Sweep Strategy (v2.4)**. The system is designed to run across Forex, Commodities, and Indices from a single chart, continuously evaluating each asset through an isolated Finite State Machine (FSM) while enforcing strict global account-level risk caps.

### User Decisions & Custom Specifications:
1. **Centralized Multi-Symbol Execution**:
   - Single EA attached to one control chart, polling all symbols via `OnTimer()` (200 ms interval) and `OnTick()`.
2. **Absolute Hard Cap on Daily Trades**:
   - **Maximum 4 trades per day** in total across the entire account (all symbols combined).
   - Under no circumstances will a 5th trade be permitted.
   - **Zero forced trades**: If market conditions or setups do not meet the strict rules, 0 trades are executed.
3. **Market Structure Shift (Module 7)**:
   - **Displacement check bypassed**: Once a candle body closes beyond the most recent opposing swing high/low, the MSS is confirmed immediately.
4. **Profit Matrix (Module 11)**:
   - **Target A (1:1 R:R)**: Closes **75%** of position volume and moves Stop Loss to **Breakeven**.
   - **Target B (1:2 R:R default)**: Closes the remaining **25%** volume (user-configurable up to 1:3 R:R).
   - **Stop-Out Lockdown**: If a trade is stopped out, the symbol is locked out for the remainder of the session (no re-entry).

---

## 2. Complete Module Specifications (M1 – M11)

### Module 1: Instrument & Universe Configuration
* **Multi-Asset Universe**: Covers Forex (Majors/Minors/Exotics), Commodities (XAUUSD, XTIUSD, XNGUSD), and Indices (US30, NAS100, SPX500, GER40, UK100).
* **Symbol Alias Mapping**: Normalizes broker-specific naming variations (e.g., `NAS100` $\to$ `USTEC`).
* **Symbol Specification Table**: Each symbol maintains its own points/pip factor, stop loss buffer, maximum allowable spread, and contract sizing specifications.

### Module 2: Time & Session Management
* **Time Reference**: Rules defined in US New York Time (EST/EDT) and converted to Broker Server Time using a configurable offset (`ServerMinusNY_Hours`, default 7).
* **Session Schedule**:
  - **Asian Range Window**: `20:00` (8:00 PM) to `00:00` (12:00 AM Midnight NY).
  - **HTF Mapping & Pre-Kill Zone**: `00:00` to `02:00` NY.
  - **Kill Zone Active Window**: `02:00` (2:00 AM London Open) to `17:00` (5:00 PM NY Close).
  - **Session End / Cleanup**: At `17:00` NY, all unfilled pending orders are cancelled. Open positions continue running to TP/SL.
  - **Daily Reset**: At `20:00` (8:00 PM NY), all daily trade counters, locks, and states reset.

### Module 3: Asian Range Boundary Calculator
* **Scanner**: Evaluates the 15-Minute (M15) chart between 8:00 PM and 12:00 AM NY (holding exactly 16 completed bars; 00:00 candle excluded).
* **Extrema**: Extracts the absolute highest wick (`asianHigh`) and lowest wick (`asianLow`) and locks them at midnight NY.
* **Sanity Filter**: Optional per-instrument min/max pip range check (disabled by default for initial testing).

### Module 4: Higher-Timeframe (HTF) Trend Analyzer
* **2-Hour Primary / 1-Hour Fallback**:
  - Evaluates swing structure on H2:
    - Impulse leg: minimum 5 candles.
    - Pullback anchor: retracement candle (lower low + bearish close for bullish leg).
    - BOS: Candle close beyond target swing high/low with $\ge 3$ bars since last break.
    - Protected Level: Pullback anchor becomes protected swing.
    - CHOCH: Close beyond protected level flips bias.
  - If H2 bias is unclear, falls back to H1. If both unclear $\to$ symbol marked `NO_TRADE` for the day.
* **Directional Filter**:
  - **Bullish Bias**: Permits **Longs only** (setups below Asian Low).
  - **Bearish Bias**: Permits **Shorts only** (setups above Asian High).

### Module 5: HTF Point of Interest (POI) Mapper
* **Zone Discovery**: Scans 2H and 1H candles for:
  1. Fair Value Gaps (FVG)
  2. Order Blocks (OB)
  3. Balanced Price Ranges (BPR)
  4. Breaker Blocks
  5. Nested FVGs
  6. Inverted FVGs (iFVG)
* **Macro Fibonacci Anchor**:
  - 0.0 at latest confirmed macro swing extreme; 1.0 at leg base/ratchet swing.
  - 50.0% Equilibrium: Longs in discount (< 50%), Shorts in premium (> 50%).
  - Golden Pocket: 61.8% to 65.0%, OTE 70.5%, floor 78.6%.
* **Position & Qualification Rule**:
  - Entire zone must lie beyond Asian extreme (below Asian Low for Longs, above Asian High for Shorts).
  - Zone is qualified upon simple price tap during the Kill Zone.

### Module 6: Real-Time Sweep & Transition Detector
* **Zone-Tap Trigger**: From 2:00 AM NY onwards, real-time tick monitoring checks if price taps any mapped HTF zone.
* **Confirmation Bypass**: No rejection candle required; the tap itself is the trigger.
* **Timeframe Switch**: On tap, execution engine shifts instantly to 5M and 1M charts, capturing the `sweepExtreme`.
* **Invalidation**: If a candle body closes beyond `sweepExtreme` before an entry fills, the setup cancels.

### Module 7: Market Structure Shift (MSS) Detector
* **Swing Structure**: Swing points identified by $N=2$ candles on each side.
* **MSS Validation**: Confirmed when a candle body closes beyond the most recent opposing swing.
* **Displacement Requirement**: Explicitly removed per user direction (any candle body close qualifies).

### Module 8: Optimal Trade Entry (OTE) Calculator
* **Fibonacci Leg**: Drawn across the impulse move from `sweepExtreme` to the furthest close of the displacement leg.
* **Entry Pocket**: Isolates the 61.8% to 78.6% pocket with a 70.0% midline.

### Module 9: Entry Pattern & Order Placement Engine
* **Pattern Priority**:
  1. Order Block (OB)
  2. Fair Value Gap (FVG)
  3. Nested FVG
  4. Breaker Block
  5. Inverted FVG (iFVG)
* **Tie-Breaker**: Closest to the 70.0% midline if multiple of the same type qualify.
* **Order Execution**: Places a passive Limit Order at the near edge of the selected entry zone.
* **Order Expiration**: Cancelled at 5:00 PM NY if unfilled.

### Module 10: Risk Management & Stop Loss Engine
* **Stop Placement**: Placed beyond the far edge of the LTF entry zone plus instrument buffer ($\approx 10$ pips on EURUSD).
* **Position Sizing**: Dynamically sizes volume to risk exactly 1.0% of account balance.
* **Spread Filter**: Skips order if spread $> 12\%$ of stop distance.
* **Global Exposure Caps**:
  - **Daily Trade Limit**: Strict hard maximum of **4 trades per day** total across all symbols.
  - **Symbol Concurrency**: Maximum 1 open trade per symbol.
  - **Currency Group Cap**: Maximum 2 open trades with identical currency exposure.
  - **Equity Group Basket**: US30, NAS100, and SPX500 grouped as a single USD-equity exposure.
  - **Total Open Risk**: Maximum cumulative open risk of 3.0% of balance.

### Module 11: Target & Profit Matrix Manager
* **Target A (1:1 R:R)**: Closes **75%** volume and moves remaining Stop Loss to **Breakeven**.
* **Target B (1:2 R:R default)**: Closes remaining **25%** volume.
* **Stop-Out Rule**: No re-entry on the same symbol that day if stopped out.

---

## 3. Finite State Machine (FSM) Architecture

Each symbol operates through the following states:

```
[STATE_WAIT_ASIAN_SESSION]
           │
           ▼ (Time reaches 8:00 PM NY)
[STATE_BUILD_ASIAN_RANGE] (16 x 15M bars)
           │
           ▼ (Time reaches 12:00 AM Midnight NY)
[STATE_MAP_HTF_ZONES] (Module 4 & 5: Trend on 2H/1H, Fib, POI Mapping)
           │
           ├── (No valid POIs or unclear bias) ──> [STATE_NO_TRADE_TODAY]
           │
           ▼ (POIs successfully mapped)
[STATE_WAIT_KILL_ZONE] (00:00 - 02:00 NY)
           │
           ▼ (Time reaches 2:00 AM NY - London Open)
[STATE_MONITOR_SWEEP_TAP] (Real-time tick tap on mapped POI)
           │
           ▼ (POI tapped! Asian extreme swept)
[STATE_SCAN_LTF_MSS] (5M/1M: candle close beyond opposing swing)
           │
           ▼ (MSS confirmed)
[STATE_EVALUATE_OTE_ENTRY] (Draws Fib, finds pattern by priority in 61.8-78.6%)
           │
           ▼ (Entry zone found & Global Risk Checks pass)
[STATE_ORDER_PENDING] (Passive limit order placed at near edge)
           │
           ├── (Price closes beyond sweepExtreme OR time = 5:00 PM NY) ──> [STATE_ORDER_CANCELLED]
           │
           ▼ (Order filled by broker)
[STATE_MANAGE_TRADE]
           │
           ├── (Reaches 1:1 R:R) ──> Closes 75% volume, moves SL to Breakeven
           │
           ├── (Reaches 1:2 R:R) ──> Closes remaining 25% volume ──> [STATE_DAY_DONE]
           │
           └── (Hits Stop Loss) ──> [STATE_STOPPED_OUT_LOCK] (Locked for the day)
```

---

## 4. Class & Component Architecture

```
LiquiditySweepEA.mq5 (Main entry point)
│
├── Include/LiquiditySweep/Defines.mqh          (Enums, Structs, State definitions)
├── Include/LiquiditySweep/Inputs.mqh           (User configurable input parameters)
├── Include/LiquiditySweep/SymbolTable.mqh      (M1: Universe & alias management)
├── Include/LiquiditySweep/TimeManager.mqh      (M2: NY time converter, session windows)
├── Include/LiquiditySweep/AsianRange.mqh       (M3: 15M scanner & extrema calculator)
├── Include/LiquiditySweep/M3_Trend.mqh         (M4: 2H/1H BOS/CHOCH trend state machine)
├── Include/LiquiditySweep/M4_HTF_POI.mqh       (M5: POI scanner, golden pocket filter)
├── Include/LiquiditySweep/A4a_SignalEngine.mqh (M6-M9: Tap, LTF MSS, OTE, pattern priority)
├── Include/LiquiditySweep/RiskManager.mqh      (M10: Sizing, spread, hard 4-trade cap)
├── Include/LiquiditySweep/TradeManager.mqh     (M11: 75% @ 1:1, BE move, 25% @ 1:2)
├── Include/LiquiditySweep/StateMachine.mqh     (Per-symbol FSM coordinator)
└── Include/LiquiditySweep/ExecutionLogger.mqh  (Stage-by-stage CSV audit trail)
```

---

## 5. Verification & Testing Strategy

1. **Module Parity Verification**:
   - Compare M3 (Trend), M4 (HTF POIs), and M4.1 (Fibonacci) outputs row-by-row against Python reference outputs.
2. **Strategy Tester Verification**:
   - Run multi-month backtests with real tick data to verify:
     - Asian range consistency across all symbols.
     - Strict 4-trade daily cap (verify log never exceeds 4 deals/day).
     - Proper partial closing (75% at 1:1) and breakeven modification.
     - No re-entry after stop-out lock.
3. **Execution Logging**:
   - Every single event, tap, MSS detection, order placement, modification, and fill is timestamped and recorded in `execution_log.csv`.
