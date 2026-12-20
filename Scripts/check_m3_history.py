import sys
sys.path.insert(0, r"d:\Quant Modle")
import MetaTrader5 as mt5
import pandas as pd
from datetime import datetime
from m3_trend.smc_engine import evaluate_single_timeframe

mt5.initialize()
test_dates = [
    "2026.01.14 07:00",
    "2026.03.18 07:00",
    "2026.08.12 07:00",
    "2026.09.16 07:00",
    "2026.10.14 07:00",
    "2026.10.29 07:00"
]

for d_str in test_dates:
    eval_time = datetime.strptime(d_str, "%Y.%m.%d %H:%M")
    rates = mt5.copy_rates_from("EURUSD", mt5.TIMEFRAME_H2, eval_time, 600)
    df = pd.DataFrame(rates)
    print(f"\n=== Date: {d_str} ===")
    for lb in [60, 100, 150, 200, 300]:
        res = evaluate_single_timeframe(df.iloc[-lb:].copy().reset_index(drop=True), "2H")
        b = res["bias"]
        ev = res["latest_event"]
        ph = f"{res['protected_high']:.5f}" if res['protected_high'] else "None"
        pl = f"{res['protected_low']:.5f}" if res['protected_low'] else "None"
        print(f"  LB {lb:3d} -> Bias: {b:8s} | Event: {ev:13s} | Prot High: {ph:7s} | Prot Low: {pl:7s}")

mt5.shutdown()
