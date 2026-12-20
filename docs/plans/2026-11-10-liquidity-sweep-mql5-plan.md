# Liquidity Sweep Strategy (v2.4) MQL5 Implementation Plan

> **For Antigravity:** REQUIRED WORKFLOW: Use `.agent/workflows/execute-plan.md` to execute this plan in single-flow mode.

**Goal:** Implement the approved Session-Based Multi-Asset Liquidity Sweep Strategy (v2.4) in MQL5, incorporating the user-approved specifications: displacement bypass on MSS, 75% partial close at 1:1 R:R + BE, 25% terminal close at 1:2 R:R, and a strict 4-trade maximum daily cap across all symbols.

**Architecture:** Centralized multi-symbol expert advisor running on a single chart with 200ms high-resolution timer polling. Each symbol runs an isolated finite state machine while shared global services enforce account-level exposure, the unbreakable 4-trade daily cap, and CSV audit logging.

**Tech Stack:** MetaTrader 5 (MQL5), Windows PowerShell, Python 3 for audit verification.

---

### Task 1: Update Inputs & Defines
**Files:**
- Modify: `Include/LiquiditySweep/Defines.mqh`
- Modify: `Include/LiquiditySweep/Inputs.mqh`

**Step 1:** Add input parameters for Target A (1:1 R:R default), Target B (1:2 R:R default), and `InpMaxDailyTrades = 4`.  
**Step 2:** Ensure enum structures support the new target levels.  
**Step 3:** Verify syntax.

---

### Task 2: Simplify Module 7 (MSS Detector)
**Files:**
- Modify: `Include/LiquiditySweep/A4a_SignalEngine.mqh`

**Step 1:** Modify the MSS detection function so that any candle body close beyond the opposing swing point immediately triggers MSS without requiring displacement checks.  
**Step 2:** Retain candle body close requirement (wick-only breakouts remain invalid).

---

### Task 3: Enforce Hard 4-Trade Ceiling in Module 10 (Risk Manager)
**Files:**
- Modify: `Include/LiquiditySweep/RiskManager.mqh`

**Step 1:** Check global trade counter across all symbols before approving any new order.  
**Step 2:** If `g_dailyTotalTrades >= InpMaxDailyTrades` (4), immediately block order placement and log reason `DAILY_TRADE_LIMIT_REACHED`.

---

### Task 4: Revise Module 11 (Profit Matrix Manager)
**Files:**
- Modify: `Include/LiquiditySweep/TradeManager.mqh`

**Step 1:** Implement Target A at 1:1 R:R to close 75% volume and move SL to Breakeven (`entryPrice`).  
**Step 2:** Implement Target B at 1:2 R:R to close remaining 25% volume.  
**Step 3:** Maintain symbol lockout on stop-out.

---

### Task 5: Compile & Verify Build
**Files:**
- Compile: `LiquiditySweepEA.mq5`

**Step 1:** Run MetaEditor 64 compiler via PowerShell.  
**Step 2:** Verify output has 0 errors and 0 warnings.

---

### Task 6: Audit & Backtest Verification
**Files:**
- Run: MT5 Strategy Tester with `tester_run.ini`
- Inspect: `execution_log.csv`

**Step 1:** Run 3-month backtest.  
**Step 2:** Parse `execution_log.csv` to verify trade count $\le 4$ per day, partial TP at 1:1, and no re-entry on stopped-out symbols.
