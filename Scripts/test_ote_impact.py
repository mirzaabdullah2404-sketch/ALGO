import sys
sys.stdout.reconfigure(encoding="utf-8")
from pathlib import Path
from datetime import datetime, timezone, timedelta
import pandas as pd
import numpy as np

sys.path.insert(0, r"D:\Quant Modle")
sys.path.insert(0, r"C:\Users\Mirza Abdullah\.gemini\antigravity\scratch\quant_trading_system")

import MetaTrader5 as mt5
from Module_4_3_FVG import FVGMapper

mt5.initialize()

m41_df = pd.read_csv(r"D:\Quant Modle\m41_parity_python.csv")
fvg_mapper = FVGMapper(show_invalidated=False)

raw_count = 0
filtered_count = 0

for idx, row in m41_df.iterrows():
    sym = row["Symbol"]
    d_str = row["EvalDate"]
    dt = datetime.strptime(d_str, "%Y.%m.%d %H:%M").replace(tzinfo=timezone.utc)
    closed_dt = dt - timedelta(seconds=1)

    for tf_str, tf_mt5 in [("2H", mt5.TIMEFRAME_H2), ("1H", mt5.TIMEFRAME_H1)]:
        rates = mt5.copy_rates_from(sym, tf_mt5, closed_dt, 200)
        df = pd.DataFrame(rates)
        
        swings = fvg_mapper._extract_swings(df)
        raw_fvgs, _ = fvg_mapper._scan_fvgs(df, dt.date())
        raw_count += len(raw_fvgs)
        
        ote_fvgs, discarded = fvg_mapper._filter_consecutive_ote(raw_fvgs, df, swings)
        filtered_count += len(ote_fvgs)

print(f"Total raw FVGs: {raw_count}")
print(f"Total OTE-filtered FVGs: {filtered_count}")
print(f"Total discarded by OTE: {raw_count - filtered_count}")
