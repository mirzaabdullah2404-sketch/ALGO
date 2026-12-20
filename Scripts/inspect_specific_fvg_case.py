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

# Case 1: EURUSD 2026.03.18 07:00 2H
dt = datetime.strptime("2026.03.18 07:00", "%Y.%m.%d %H:%M").replace(tzinfo=timezone.utc)
rates = mt5.copy_rates_from("EURUSD", mt5.TIMEFRAME_H2, dt - timedelta(seconds=1), 200)
df = pd.DataFrame(rates)

fvg_mapper = FVGMapper(show_invalidated=False)
res = fvg_mapper.detect_fvgs(df)
for f in res.active_fvgs:
    f_time = datetime.fromtimestamp(f.time_formation, tz=timezone.utc).strftime("%Y.%m.%d %H:%M")
    print(f"FVG {f.direction.name}: {f.original_bottom:.5f} - {f.original_top:.5f} | BarTime: {f_time} | Status: {f.status.value} | is_cluster: {f.is_consecutive_cluster}")
