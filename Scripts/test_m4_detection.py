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

sym = "EURUSD"
d_str = "2026.01.14 07:00"
dt = datetime.strptime(d_str, "%Y.%m.%d %H:%M").replace(tzinfo=timezone.utc)
closed_dt = dt - timedelta(seconds=1)

# Test 2H
rates_2h = mt5.copy_rates_from(sym, mt5.TIMEFRAME_H2, closed_dt, 200)
df_2h = pd.DataFrame(rates_2h)

bb_mapper = BreakerBlockMapper()
bb_res_2h = bb_mapper.detect_breaker_blocks(df_2h)
print(f"2H Breakers found: {len(bb_res_2h.active_breakers)}")
for b in bb_res_2h.active_breakers:
    print(f"  Breaker {b.breaker_type.value}: {b.zone_bottom:.5f} - {b.zone_top:.5f}, status={b.status.value}, anchor_time={b.anchor_time}")

fvg_mapper = FVGMapper()
fvg_res_2h = fvg_mapper.detect_fvgs(df_2h)
print(f"2H FVGs found: {len(fvg_res_2h.active_fvgs)}")
for f in fvg_res_2h.active_fvgs:
    print(f"  FVG {f.direction.name}: {f.original_bottom:.5f} - {f.original_top:.5f}, status={f.status.value}, formation_time={f.time_formation}")

# Test 1H
rates_1h = mt5.copy_rates_from(sym, mt5.TIMEFRAME_H1, closed_dt, 200)
df_1h = pd.DataFrame(rates_1h)
bb_res_1h = bb_mapper.detect_breaker_blocks(df_1h)
print(f"\n1H Breakers found: {len(bb_res_1h.active_breakers)}")
for b in bb_res_1h.active_breakers:
    print(f"  Breaker {b.breaker_type.value}: {b.zone_bottom:.5f} - {b.zone_top:.5f}, status={b.status.value}, anchor_time={b.anchor_time}")

fvg_res_1h = fvg_mapper.detect_fvgs(df_1h)
print(f"1H FVGs found: {len(fvg_res_1h.active_fvgs)}")
for f in fvg_res_1h.active_fvgs:
    print(f"  FVG {f.direction.name}: {f.original_bottom:.5f} - {f.original_top:.5f}, status={f.status.value}, formation_time={f.time_formation}")
