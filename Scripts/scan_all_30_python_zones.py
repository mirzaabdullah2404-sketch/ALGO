import sys
from pathlib import Path
from datetime import datetime, timezone, timedelta
import pandas as pd
import numpy as np

sys.path.insert(0, r"D:\Quant Modle")
sys.path.insert(0, r"C:\Users\Mirza Abdullah\.gemini\antigravity\scratch\quant_trading_system")

import MetaTrader5 as mt5
from Module_4_2_BreakerBlock import BreakerBlockMapper, BreakerType, BreakerStatus
from Module_4_3_FVG import FVGMapper, FVGDirection, FVGStatus

if not mt5.initialize():
    print("MT5 Init failed")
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

bb_mapper = BreakerBlockMapper(show_invalidated=False)
fvg_mapper = FVGMapper(show_invalidated=False)

print("=== SCANNING 30 CASES FOR BREAKER BLOCKS & FVGS IN PYTHON ===")
total_breakers = 0
total_fvgs = 0

for sym in symbols:
    for d_str in dates:
        dt = datetime.strptime(d_str, "%Y.%m.%d %H:%M").replace(tzinfo=timezone.utc)
        closed_dt = dt - timedelta(seconds=1)

        for tf_str, tf_mt5 in [("2H", mt5.TIMEFRAME_H2), ("1H", mt5.TIMEFRAME_H1)]:
            rates = mt5.copy_rates_from(sym, tf_mt5, closed_dt, 200)
            df = pd.DataFrame(rates)
            
            # Breakers
            bb_res = bb_mapper.detect_breaker_blocks(df)
            for b in bb_res.active_breakers:
                total_breakers += 1
                b_time = b.anchor_candle_time
                b_time_str = datetime.fromtimestamp(b_time, tz=timezone.utc).strftime("%Y.%m.%d %H:%M") if isinstance(b_time, (int, float, np.integer, np.floating)) else str(b_time)
                print(f"[{sym} {d_str} {tf_str}] BREAKER {b.breaker_type.value}: {b.zone_bottom:.5f} - {b.zone_top:.5f} | BarTime: {b_time_str} | Status: {b.status.value}")

            # FVGs
            fvg_res = fvg_mapper.detect_fvgs(df)
            for f in fvg_res.active_fvgs:
                total_fvgs += 1
                f_time_str = datetime.fromtimestamp(f.time_formation, tz=timezone.utc).strftime("%Y.%m.%d %H:%M") if isinstance(f.time_formation, (int, float, np.integer, np.floating)) else str(f.time_formation)
                print(f"[{sym} {d_str} {tf_str}] FVG {f.direction.name}: {f.original_bottom:.5f} - {f.original_top:.5f} | BarTime: {f_time_str} | Status: {f.status.value}")

print(f"\nTotal Active Breakers: {total_breakers}, Total Active FVGs: {total_fvgs}")
