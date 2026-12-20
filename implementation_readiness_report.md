# Implementation Readiness Audit Report (EGM Stage 9)

**Target Document:** `docs/plans/2026-11-10-liquidity-sweep-mql5-plan.md` (Lines 1–67)  
**Standard:** `implementation-readiness-standard.md`  
**Review Swarm:** `egm-implementation-readiness`, `egm-codebase-details`, `egm-style`  
**Audit Date:** 2026-11-16  
**Status:** 🔴 **FAILED (Blockers Identified)**

---

## Executive Summary

The implementation plan fails the Implementation Readiness Standard and violates the Zero-Decision Rule. An engineer or automated agent executing this plan would be blocked by architectural omissions, non-existent variable references, variable name collisions, and phantom enum requirements. 

Critically, the plan omits `Include/LiquiditySweep/StateMachine.mqh` from its file boundaries. Because `StateMachine.mqh` drives the live multi-symbol execution engine in `LiquiditySweepEA.mq5`, applying changes only to `A4a_SignalEngine.mqh` leaves the active trading algorithm executing outdated displacement checks and desynchronized trade limits.

---

## Traceability Matrix

| Finding ID | Severity | Vector | Scope | Reviewer Source | Status |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **F-01** | 🔴 Blocker | Architecture / Scope Boundary | Tasks 2, 3, 4 (`StateMachine.mqh`) | Readiness & Codebase | Open |
| **F-02** | 🔴 Blocker | Codebase Contradiction / Identifiers | Task 3 (Lines 33–39, `RiskManager.mqh`) | Readiness & Codebase | Open |
| **F-03** | 🔴 Blocker | Phantom Requirement / Zero-Decision | Task 1 Step 2 (Line 19, `Defines.mqh`) | Readiness & Codebase | Open |
| **F-04** | 🟡 Major | Ambiguous Delta / Code Duplication | Task 4 (Lines 42–49, `TradeManager.mqh`) | Readiness & Codebase | Open |
| **F-05** | 🟡 Major | Vagueness / Actionability Gaps | Tasks 1–4 (Lines 13–49) | Readiness | Open |
| **F-06** | 🟡 Major | Verification Specification Gap | Task 6 (Lines 61–67, `tester_run.ini`) | Readiness & Codebase | Open |
| **F-07** | 🟡 Major | Hyperbolic Phrasing | Architecture (Line 7) | Style | Open |
| **F-08** | 🟢 Nit | Terminological Drift | Lines 5, 7, 18, 33, 38 | Style | Open |
| **F-09** | 🟢 Nit | Imprecise Task 2 Title | Task 2 (Line 24) | Style | Open |
| **F-10** | 🟢 Nit | Missing MetaEditor CLI Command | Task 5 (Lines 52–58) | Codebase | Open |

---

## Detailed Findings & Actionable Remediations

### 🔴 F-01: Omission of Core Execution Engine (`StateMachine.mqh`) from Scope Boundary
* **Severity:** Blocker
* **Affected Scope:** Task 2 (Lines 24–31), Task 3 (Lines 33–40), Task 4 (Lines 42–49)
* **Problem:**  
  The plan confines changes to `A4a_SignalEngine.mqh`, `RiskManager.mqh`, and `TradeManager.mqh`. However, the live runtime state machine executing inside `LiquiditySweepEA.mq5` (`OnTimer()`) is driven by `Include/LiquiditySweep/StateMachine.mqh`:
  1. **MSS Displacement Logic:** `CSymbolStateMachine::ProcessStateWaitMSS` (`StateMachine.mqh:465-477`) contains its own MSS displacement check. Modifying only `A4a_SignalEngine.mqh` leaves the active live EA executing displacement checks.
  2. **Risk Gating:** Order placement checks for daily trades and risk caps take place inside `CSymbolStateMachine::ExecuteOrderPlacement` (`StateMachine.mqh:755-763`).
  3. **Trade Lifecycle:** Target monitoring transitions (`STATE_MANAGING_TRADE` to `STATE_DONE_FOR_DAY`) occur in `CSymbolStateMachine::ProcessStateManagingTrade` (`StateMachine.mqh:922-965`).
* **Required Remediation:**  
  Add `Include/LiquiditySweep/StateMachine.mqh` to the target file list for Tasks 2, 3, and 4. Specify the exact changes required in `ProcessStateWaitMSS`, `ExecuteOrderPlacement`, and `ProcessStateManagingTrade`.

---

### 🔴 F-02: Contradicts Architecture and Non-Existent Identifiers in Trade Limit Check
* **Severity:** Blocker
* **Affected Scope:** Task 1 (Line 18), Task 3 (Lines 33–39)
* **Problem:**  
  Task 3 instructs the implementer to check `g_dailyTotalTrades >= InpMaxDailyTrades` and log reason `DAILY_TRADE_LIMIT_REACHED` in `RiskManager.mqh`.
  1. `g_dailyTotalTrades`, `InpMaxDailyTrades`, and `DAILY_TRADE_LIMIT_REACHED` do not exist in the codebase.
  2. In the existing codebase (`Inputs.mqh:89` and `tester_run.ini:19`), the parameter is `InpMaxDailyTradesTotal = 4`.
  3. `CRiskManager` is a stateless class of static utilities (`CRiskManager::GetDailyTradesTotal()`). It does not hold global counters or approve orders.
  4. Daily trade cap enforcement is evaluated in `CSymbolStateMachine::ExecuteOrderPlacement()` (`StateMachine.mqh:755-762`).
* **Required Remediation:**  
  Eliminate references to `g_dailyTotalTrades` and `InpMaxDailyTrades`. Update Task 3 to target `CSymbolStateMachine::ExecuteOrderPlacement()` in `StateMachine.mqh`, verifying that it calls `CRiskManager::GetDailyTradesTotal()` against `InpMaxDailyTradesTotal` and logs through `CExecutionLogger`.

---

### 🔴 F-03: Phantom Enum Requirement for Target Levels (Zero-Decision Rule Violation)
* **Severity:** Blocker
* **Affected Scope:** Task 1 Step 2 (Line 19, `Defines.mqh`)
* **Problem:**  
  Task 1 Step 2 states: *"Ensure enum structures support the new target levels."* In `Defines.mqh`, there is no enum representing target levels. Target levels are continuous numeric prices computed mathematically from Risk:Reward ratios (`InpTP1_RR = 1.0;`, `InpTP2_RR = 2.0;`). Demanding enum changes forces the implementer to guess whether to create artificial enums.
* **Required Remediation:**  
  Remove Task 1 Step 2, or clarify that target levels are purely floating-point multipliers defined in `Inputs.mqh` and handled in `TradeManager.mqh`.

---

### 🟡 F-04: Ambiguous Scope in Module 11 (Profit Matrix Manager)
* **Severity:** Major
* **Affected Scope:** Task 4 (Lines 42–49, `TradeManager.mqh`)
* **Problem:**  
  `TradeManager.mqh` lines 89–92 and 227–287 already implement partial close of `InpPartialClosePercent` (75%) at `InpTP1_RR` (1.0), breakeven stop loss modification, and closing the remaining 25% at `InpTP2_RR` (2.0). The task does not specify what code needs to be modified, nor does it address broker minimum volume constraints (e.g., handling 0.01 lot partial close normalization).
* **Required Remediation:**  
  Clarify whether `TradeManager.mqh` requires code changes or audit verification. Document the volume normalization edge case handling (`if(curVol - closeVol < minLot) closeVol = curVol;`).

---

### 🟡 F-05: Non-Actionable Steps Across Tasks 1–4 (Vagueness)
* **Severity:** Major
* **Affected Scope:** Tasks 1–4 (Lines 13–49)
* **Problem:**  
  Steps use high-level descriptions (e.g., "Modify the MSS detection function so that any candle body close beyond the opposing swing point immediately triggers MSS without requiring displacement checks") without specifying whether to deprecate inputs (`InpRequireMSSDisplacement`), hardcode defaults, or adjust specific lines in `A4a_SignalEngine.mqh:370-391`.
* **Required Remediation:**  
  Provide exact before/after code diffs or explicit function modification instructions for each task step.

---

### 🟡 F-06: Verification Specification & Environment Gap
* **Severity:** Major
* **Affected Scope:** Task 6 (Lines 61–67)
* **Problem:**  
  Task 6 requires a "3-month backtest", but `tester_run.ini` configures a 2-year backtest (`FromDate=2024.11.01`, `ToDate=2026.11.06`). Furthermore, the generated log path in MT5 is `MQL5\Files\LiquiditySweep\execution_log.csv` rather than the workspace root, and no command or script path is provided for the Python verification check.
* **Required Remediation:**  
  Specify the exact start and end dates for the test in `tester_run.ini`, provide the command to invoke MetaTrader 5 in tester mode, and specify the exact Python verification script path and assertions (maximum daily deals <= 4, 75% partial close execution, zero deals after stop-out).

---

### 🟡 F-07: Hyperbolic Phrasing in Architecture
* **Severity:** Major
* **Affected Scope:** Line 7 (`Architecture`)
* **Problem:**  
  "Unbreakable 4-trade daily cap" is uncalibrated promotional language.
* **Required Remediation:**  
  Replace with objective phrasing: "the 4-trade daily limit".

---

### 🟢 F-08 to F-10: Minor Editorial & Tooling Improvements
* **F-08 (Nit):** Standardize terminology across the plan to "4-trade daily limit" instead of alternating between "cap", "ceiling", and "limit".
* **F-09 (Nit):** Update Task 2 title to `Bypass Displacement Check in Module 7 (MSS Detector)` to reflect the exact technical delta.
* **F-10 (Nit):** Specify the exact MetaEditor compiler command syntax:
  ```powershell
  & "C:\Program Files\MetaTrader 5\metaeditor64.exe" /compile:"LiquiditySweepEA.mq5" /log:"compile_test.log"
  ```
