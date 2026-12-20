import sys
import os
from pathlib import Path
from datetime import datetime, timezone, timedelta
import pandas as pd
import numpy as np

# Add project root to sys.path
sys.path.insert(0, r"d:\Quant Modle")

import MetaTrader5 as mt5
from m3_trend.smc_engine import evaluate_single_timeframe
from m3_trend.domain import TrendBias, StructureType, TimeframeStructure
from m3_trend.trend_analyzer import DirectionalBiasFilter

if not mt5.initialize():
    print("[ERROR] MT5 initialization failed")
    sys.exit(1)

symbols = ["EURUSD", "GBPUSD", "USDJPY"]
dates = [
    "2026.01.14 07:00",
    "2026.02.18 07:00",
    "2026.03.18 07:00",
    "2026.04.15 07:00",
    "2026.05.20 07:00",
    "2026.06.17 07:00",
    "2026.07.15 07:00",
    "2026.08.19 07:00",
    "2026.09.16 07:00",
    "2026.10.29 07:00"
]

lookback = 200
records = []

for sym in symbols:
    for d_str in dates:
        # Treat server datetime as UTC timestamp to prevent Windows local timezone shift (+5h)
        dt = datetime.strptime(d_str, "%Y.%m.%d %H:%M").replace(tzinfo=timezone.utc)
        closed_dt = dt - timedelta(seconds=1)

        # 1. Evaluate 2H
        rates_2h = mt5.copy_rates_from(sym, mt5.TIMEFRAME_H2, closed_dt, lookback)
        df_2h = pd.DataFrame(rates_2h)
        res_2h = evaluate_single_timeframe(df_2h, "2H")

        # 2. Evaluate 1H
        rates_1h = mt5.copy_rates_from(sym, mt5.TIMEFRAME_H1, closed_dt, lookback)
        df_1h = pd.DataFrame(rates_1h)
        res_1h = evaluate_single_timeframe(df_1h, "1H")

        # 3. Waterfall evaluation
        h2_struct = TimeframeStructure(
            timeframe="2H",
            trend=TrendBias(res_2h["bias"]),
            latest_structure=StructureType(res_2h["latest_event"]) if res_2h["latest_event"] != "NONE" else StructureType.NONE,
            swing_high=res_2h["protected_high"],
            swing_low=res_2h["protected_low"],
            is_clear=(res_2h["bias"] != "UNCLEAR")
        )
        h1_struct = TimeframeStructure(
            timeframe="1H",
            trend=TrendBias(res_1h["bias"]),
            latest_structure=StructureType(res_1h["latest_event"]) if res_1h["latest_event"] != "NONE" else StructureType.NONE,
            swing_high=res_1h["protected_high"],
            swing_low=res_1h["protected_low"],
            is_clear=(res_1h["bias"] != "UNCLEAR")
        )

        overall_bias, active_tf, can_long, can_short, conf, notes = DirectionalBiasFilter.evaluate_waterfall(h2_struct, h1_struct)

        records.append({
            "Symbol": sym,
            "EvalDate": d_str,
            "Lookback": lookback,
            "OverallBias": overall_bias.value,
            "ActiveTF": active_tf,
            "H2_Bias": res_2h["bias"],
            "H2_Event": res_2h["latest_event"],
            "H2_ProtHigh": res_2h["protected_high"] or 0.0,
            "H2_ProtLow": res_2h["protected_low"] or 0.0,
            "H1_Bias": res_1h["bias"],
            "H1_Event": res_1h["latest_event"],
            "H1_ProtHigh": res_1h["protected_high"] or 0.0,
            "H1_ProtLow": res_1h["protected_low"] or 0.0,
        })

mt5.shutdown()

py_df = pd.DataFrame(records)
py_csv_path = r"d:\Quant Modle\m3_parity_python.csv"
py_df.to_csv(py_csv_path, index=False)
print(f"[SUCCESS] Python M3 parity CSV written to: {py_csv_path}")

# Load MQL5 CSV from tester agent
mql_csv_path = r"C:\Users\Mirza Abdullah\AppData\Roaming\MetaQuotes\Tester\D0E8209F77C8CF37AD8BF550E51FF075\Agent-127.0.0.1-3000\MQL5\Files\LiquiditySweep\m3_parity_mql5.csv"
mql_df = pd.read_csv(mql_csv_path)

print("\n" + "="*80)
print("             M3 TREND MODULE PARITY COMPARISON (PYTHON VS MQL5)")
print("="*80)

total_rows = len(py_df)
bias_matches = 0
event_matches = 0
level_matches = 0

mismatches = []

for i in range(total_rows):
    py_row = py_df.iloc[i]
    mql_row = mql_df.iloc[i]

    sym = py_row["Symbol"]
    d_str = py_row["EvalDate"]

    # Check overall bias
    bias_match = (py_row["OverallBias"] == mql_row["OverallBias"])
    if bias_match:
        bias_matches += 1

    # Check H2 & H1 events
    h2_ev_match = (py_row["H2_Event"] == mql_row["H2_Event"])
    h1_ev_match = (py_row["H1_Event"] == mql_row["H1_Event"])
    ev_match = (h2_ev_match and h1_ev_match)
    if ev_match:
        event_matches += 1

    # Check protected levels (within 0.1 pip)
    h2_ph_match = abs(py_row["H2_ProtHigh"] - mql_row["H2_ProtHigh"]) < 0.0001
    h2_pl_match = abs(py_row["H2_ProtLow"] - mql_row["H2_ProtLow"]) < 0.0001
    h1_ph_match = abs(py_row["H1_ProtHigh"] - mql_row["H1_ProtHigh"]) < 0.0001
    h1_pl_match = abs(py_row["H1_ProtLow"] - mql_row["H1_ProtLow"]) < 0.0001
    lvl_match = (h2_ph_match and h2_pl_match and h1_ph_match and h1_pl_match)
    if lvl_match:
        level_matches += 1

    if not (bias_match and ev_match and lvl_match):
        mismatches.append({
            "Symbol": sym,
            "Date": d_str,
            "Py_Bias": py_row["OverallBias"],
            "Mql_Bias": mql_row["OverallBias"],
            "Py_H2_Ev": py_row["H2_Event"],
            "Mql_H2_Ev": mql_row["H2_Event"],
            "Py_H1_Ev": py_row["H1_Event"],
            "Mql_H1_Ev": mql_row["H1_Event"],
            "Py_H2_PH": py_row["H2_ProtHigh"],
            "Mql_H2_PH": mql_row["H2_ProtHigh"],
            "Py_H2_PL": py_row["H2_ProtLow"],
            "Mql_H2_PL": mql_row["H2_ProtLow"],
            "Py_H1_PH": py_row["H1_ProtHigh"],
            "Mql_H1_PH": mql_row["H1_ProtHigh"],
            "Py_H1_PL": py_row["H1_ProtLow"],
            "Mql_H1_PL": mql_row["H1_ProtLow"],
        })

print(f"Total Evaluated Test Cases : {total_rows} (3 symbols x 10 dates)")
print(f"Overall Trend Bias Matches : {bias_matches} / {total_rows} ({100.0 * bias_matches / total_rows:.1f}%)")
print(f"Structure Event Matches    : {event_matches} / {total_rows} ({100.0 * event_matches / total_rows:.1f}%)")
print(f"Protected Level Matches    : {level_matches} / {total_rows} ({100.0 * level_matches / total_rows:.1f}%)")

if mismatches:
    print(f"\n[MISMATCHES FOUND: {len(mismatches)}]")
    for m in mismatches:
        print(m)
else:
    print("\n>>> PERFECT 100% PARITY CONFIRMED ACROSS ALL TEST CASES! <<<")
