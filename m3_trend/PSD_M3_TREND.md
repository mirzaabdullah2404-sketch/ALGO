# PRODUCT SPECIFICATION DOCUMENT (PSD): MODULE 3 — HTF MACRO MARKET STRUCTURE ENGINE

**System:** 11-Module Quantitative Algorithmic Trading Platform  
**Language / Framework:** Python 3.10+ | `aiomql` | MetaTrader 5 (MT5) | Plotly  
**Document Name:** `PSD_M3_TREND.md`  
**Status:** Production Ready Specification & Architecture Document  
**Package Folder:** `quant_trading_system/M 3 TREND/`  
**Version:** 2.0.0 Production Release  

---

## 1. Executive Summary & Product Objectives

**Module 3 (`M 3 TREND`)** is the foundational 2-Hour Higher Timeframe (2H HTF) Macro Market Structure & Directional Bias Engine of the quantitative trading system. It evaluates continuous 2H OHLC candlestick feeds via a deterministic **Two-Phase Swing State Engine (Zig-Zag Architecture)** equipped with strict **Leg Maturity Filtering** (`candles_in_leg >= 5`).

The engine eliminates subjective discretionary charting, noisy false breakouts, and premature ratcheting. It provides downstream modules (e.g., Module 4 HTF POI, Module 4.1 Fibonacci, Module 4.2 Breaker Blocks, and Module 5 Liquidity) with unambiguous macro directional bias (`BULLISH` vs `BEARISH`), protected structural invalidation levels, dynamic expansion targets, and validated Break of Structure (`BOS`) / Market Structure Shift (`MSS` / `CHOCH`) pivot milestones.

### Core Design Principles:
1. **Asset Agnostic Price Geometry**:
   - Zero hardcoded pip thresholds, symbol-specific spreads, or asset-dependent tolerances.
   - Evaluates pure bar-by-bar geometric swing relationships identically across Crypto (BTC, ETH), Stock Indices (US30, NAS100), Energies, Precious Metals (XAUUSD), and Forex.
2. **Lag Elimination & Deterministic State Machine**:
   - Replaces lagging fixed rolling lookback windows with a deterministic finite state machine (FSM) updating sequentially on candle close.
3. **Leg Maturity & Meaningful Retracement Filter**:
   - Protects against micro-fluctuation noise by requiring an impulse leg to mature (`candles_in_leg >= 5`) along with confirmed candle color retracement (`low < prev_low AND close < open` for Bullish) before registering a pullback anchor.
4. **Institutional Protected Pivot Ratcheting**:
   - Establishes non-repainting invalidation points:
     - **Bullish Trend**: `protected_low` locked to deepest swing anchor established during pullback leg prior to BOS confirmation.
     - **Bearish Trend**: `protected_high` locked to highest swing anchor established during rally leg prior to BOS confirmation.
5. **Clean Structural Signal Decoupling**:
   - Distinguishes trend continuations (`BOS_BULLISH`, `BOS_BEARISH`) from trend reversals (`CHOCH_BULLISH`, `CHOCH_BEARISH`).

---

## 2. Directory Architecture & Module Sitemap

```text
quant_trading_system/
├── M 3 TREND/                                    <-- MODULE 3 PACKAGE DIRECTORY
│   ├── __init__.py                               <-- Package Exports & Public API
│   ├── domain.py                                 <-- Domain Models (TrendBias, StructureType, TimeframeStructure)
│   ├── interfaces.py                             <-- Abstract Protocol Specifications (IHTFTrendAnalyzer)
│   ├── smc_engine.py                             <-- Core Two-Phase Swing State Engine with Leg Maturity Filter
│   ├── trend_analyzer.py                         <-- Directional Bias Filter & Macro Waterfall Alignment
│   ├── plotter.py                                <-- TradingView-style Interactive Plotly Visualizer
│   └── PSD_M3_TREND.md                           <-- Product Specification Document (This File)
│
├── test_module_3_trend.py                        <-- Unified Test Runner & Benchmark Suite
├── plot_m3_trend.py                              <-- Interactive Visualizer CLI Entrypoint
├── M3_TREND_USER_MANUAL.md                       <-- User Operational Manual
├── PSD_Module_4_1_Fibonacci.md                   <-- Downstream Module 4.1 PSD
└── MODULE_2_PRODUCT_SPECIFICATION_DOCUMENT.md    <-- Upstream Module 2 PSD
```

---

## 3. Mathematical Formulations & State Machine Logic

The state machine processes bars sequentially $i = 0, 1, 2, \dots, n-1$:

```
                       ┌─────────────────────────────┐
                       │     Warmup Initialization   │
                       │     (First 30% of bars)     │
                       └──────────────┬──────────────┘
                                      │
                 ┌────────────────────┴────────────────────┐
                 ▼ (Close >= Start)                        ▼ (Close < Start)
     ┌───────────────────────┐                 ┌───────────────────────┐
     │  BULLISH: EXTENDING   │                 │   BEARISH: EXTENDING  │
     └───────────┬───────────┘                 └───────────┬───────────┘
                 │                                         │
        candles >= 5 & Retracement                candles >= 5 & Retracement
                 │                                         │
                 ▼                                         ▼
     ┌───────────────────────┐                 ┌───────────────────────┐
     │   BULLISH: PULLBACK   │                 │   BEARISH: PULLBACK   │
     │  (Tracks swing_anchor)│                 │  (Tracks swing_anchor)│
     └───────────┬───────────┘                 └───────────┬───────────┘
                 │                                         │
    Close > target_high (BOS)                 Close < target_low (BOS)
    Lock protected_low = anchor               Lock protected_high = anchor
                 │                                         │
                 └───────────────► EXTENDING ◄─────────────┘
```

### 3.1 Bullish State Machine Rules
1. **EXTENDING Phase**:
   - Increments `candles_in_leg += 1`.
   - `extreme_price = max(extreme_price, high[i])`.
   - **Retracement Condition**:
     $$\text{Transition to PULLBACK} \iff \text{candles\_in\_leg} \ge 5 \land \text{low}[i] < \text{low}[i-1] \land \text{close}[i] < \text{open}[i]$$
   - If condition met: `phase = PULLBACK`, `swing_anchor = low[i]`.
2. **PULLBACK Phase**:
   - `swing_anchor = min(swing_anchor, low[i])`.
   - **Break of Structure (BOS)**:
     $$\text{BOS\_BULLISH} \iff \text{close}[i] > \text{target\_high} \land (i - \text{last\_break\_idx}) \ge 3$$
     - Action: `protected_low = swing_anchor`, `target_high = high[i]`, `candles_in_leg = 0`, `phase = EXTENDING`, `swing_anchor = None`.
3. **Change of Character (CHOCH Reversal)**:
   - Evaluated on every bar:
     $$\text{CHOCH\_BEARISH} \iff \text{protected\_low is set} \land \text{close}[i] < \text{protected\_low}$$
     - Action: `bias = BEARISH`, `protected_high = target_high`, `target_low = low[i]`, `protected_low = None`, `phase = EXTENDING`, `candles_in_leg = 0`.

### 3.2 Bearish State Machine Rules
1. **EXTENDING Phase**:
   - Increments `candles_in_leg += 1`.
   - `extreme_price = min(extreme_price, low[i])`.
   - **Retracement Condition**:
     $$\text{Transition to PULLBACK} \iff \text{candles\_in\_leg} \ge 5 \land \text{high}[i] > \text{high}[i-1] \land \text{close}[i] > \text{open}[i]$$
   - If condition met: `phase = PULLBACK`, `swing_anchor = high[i]`.
2. **PULLBACK Phase**:
   - `swing_anchor = max(swing_anchor, high[i])`.
   - **Break of Structure (BOS)**:
     $$\text{BOS\_BEARISH} \iff \text{close}[i] < \text{target\_low} \land (i - \text{last\_break\_idx}) \ge 3$$
     - Action: `protected_high = swing_anchor`, `target_low = low[i]`, `candles_in_leg = 0`, `phase = EXTENDING`, `swing_anchor = None`.
3. **Change of Character (CHOCH Reversal)**:
   - Evaluated on every bar:
     $$\text{CHOCH\_BULLISH} \iff \text{protected\_high is set} \land \text{close}[i] > \text{protected\_high}$$
     - Action: `bias = BULLISH`, `protected_low = target_low`, `target_high = high[i]`, `protected_high = None`, `phase = EXTENDING`, `candles_in_leg = 0`.

---

## 4. Data Contracts & Domain Models

### `TrendBias` (Enum)
- `BULLISH`: Consecutive higher highs & higher lows confirmed by Bullish BOS or Bullish CHOCH.
- `BEARISH`: Consecutive lower highs & lower lows confirmed by Bearish BOS or Bearish CHOCH.
- `BOTTLENECK`: Consolidation within equal extremes.
- `UNCLEAR`: Insufficient warmup history or undefined trend.

### `StructureType` (Enum)
- `BOS_BULLISH`: Confirmed body close above active dynamic peak.
- `BOS_BEARISH`: Confirmed body close below active dynamic trough.
- `CHOCH_BULLISH`: Confirmed body close above protected high (bearish-to-bullish flip).
- `CHOCH_BEARISH`: Confirmed body close below protected low (bullish-to-bearish flip).
- `NONE`: No new structural break on the current bar.

### `TimeframeStructure` (Data Class)
```python
@dataclass
class TimeframeStructure:
    timeframe: str                         # "2H" (Primary) or "1D" (Macro)
    trend: TrendBias                       # BULLISH, BEARISH, UNCLEAR
    latest_structure: StructureType        # BOS_BULLISH, CHOCH_BEARISH, etc.
    protected_swing_high: Optional[float]  # Macro invalidation ceiling
    protected_swing_low: Optional[float]   # Macro invalidation floor
    dynamic_unconfirmed_high: Optional[float] # Active expansion target high
    dynamic_unconfirmed_low: Optional[float]  # Active expansion target low
    expansion_state: str                   # "EXTENDING" or "PULLBACK"
    is_clear: bool                         # True when structural shift is validated
    last_updated: datetime                 # UTC timestamp of evaluation
```

---

## 5. Visualizer & Charting Architecture

The visualizer (`plotter.py` & `plot_m3_trend.py`) delivers high-definition TradingView-grade interactive charts:
- **Dark Theme Canvas**: `#131722` paper/plot background with `#2A2E39` gridlines.
- **TradingView Candlesticks**: `#2962FF` royal blue bullish candles and `#EF5350` coral red bearish candles.
- **Horizontal Broken Swing Level**: Spans precisely from swing peak/trough candle time to confirming breakout candle time.
- **Centered BOS / MSS Badge**: White-bordered label box (`BOS` or `MSS`) centered directly on the horizontal broken line.
- **ZigZag Structure Rays**: Crisp white line connecting `Origin -> Peak -> Pullback -> Expansion`.
- **Right Scale Price Badges**: Dark blue `#1E222D` High/Low price tags.

---

## 6. Execution & Verification Commands

```powershell
# 1. Evaluate market structure bias & pivots on a single symbol:
py -3 test_module_3_trend.py EURUSD
py -3 test_module_3_trend.py BTC
py -3 test_module_3_trend.py US30

# 2. Run multi-asset benchmark suite across 10 asset classes:
py -3 test_module_3_trend.py --suite 10

# 3. Run isolated automated unit tests:
py -3 test_module_3_trend.py --unit

# 4. Generate interactive TradingView Plotly chart:
py -3 plot_m3_trend.py BTC
py -3 plot_m3_trend.py EURUSD

# 5. Open generated HTML chart in default web browser:
Start-Process output/tradingview_m3_btc.html
```
