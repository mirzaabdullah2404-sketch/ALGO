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

# Read M3/M4.1 parity outputs to get exact Bias and EQ500
m41_df = pd.read_csv(r"D:\Quant Modle\m41_parity_python.csv")

if not mt5.initialize():
    print("MT5 Init failed")
    sys.exit(1)

bb_mapper = BreakerBlockMapper(show_invalidated=False)
fvg_mapper = FVGMapper(show_invalidated=False)

qualifying_python_zones = []

for idx, row in m41_df.iterrows():
    sym = row["Symbol"]
    d_str = row["EvalDate"]
    bias = row["Bias"]
    eq500 = float(row["EQ500"])
    
    dt = datetime.strptime(d_str, "%Y.%m.%d %H:%M").replace(tzinfo=timezone.utc)
    closed_dt = dt - timedelta(seconds=1)

    # 1. Asian Range on 15M (17 bars ending at 07:00 server: 02:45 to 06:45 closed bars, or 03:00 to 07:00)
    # 03:00 to 07:00 is 16 bars of 15M (03:00, 03:15 ... 06:45)
    rates_15m = mt5.copy_rates_from(sym, mt5.TIMEFRAME_M15, closed_dt, 16)
    df_15m = pd.DataFrame(rates_15m)
    asian_high = float(df_15m["high"].max())
    asian_low = float(df_15m["low"].min())

    for tf_str, tf_mt5 in [("2H", mt5.TIMEFRAME_H2), ("1H", mt5.TIMEFRAME_H1)]:
        rates = mt5.copy_rates_from(sym, tf_mt5, closed_dt, 200)
        df = pd.DataFrame(rates)

        # A. Breakers
        bb_res = bb_mapper.detect_breaker_blocks(df)
        for b in bb_res.active_breakers:
            is_bull = (b.breaker_type == BreakerType.BULLISH)
            top = b.zone_top
            bot = b.zone_bottom
            
            # 1. Bias direction filter
            if is_bull and bias != "BULLISH": continue
            if not is_bull and bias != "BEARISH": continue

            # 2. Beyond Asian Range
            if is_bull and top >= asian_low: continue
            if not is_bull and bot <= asian_high: continue

            # 3. Premium / Discount (Longs in Discount <= EQ, Shorts in Premium >= EQ)
            if is_bull and top > eq500: continue
            if not is_bull and bot < eq500: continue

            b_time = b.anchor_candle_time
            b_time_str = datetime.fromtimestamp(b_time, tz=timezone.utc).strftime("%Y.%m.%d %H:%M") if isinstance(b_time, (int, float, np.integer, np.floating)) else str(b_time)

            qualifying_python_zones.append({
                "Symbol": sym,
                "EvalDate": d_str,
                "Type": "BREAKER",
                "Timeframe": tf_str,
                "Direction": "BULLISH" if is_bull else "BEARISH",
                "BarTime": b_time_str,
                "Top": round(top, 5),
                "Bottom": round(bot, 5),
                "Status": b.status.value,
                "AsianHigh": round(asian_high, 5),
                "AsianLow": round(asian_low, 5),
                "EQ500": round(eq500, 5)
            })

        # B. FVGs
        fvg_res = fvg_mapper.detect_fvgs(df)
        for f in fvg_res.active_fvgs:
            is_bull = (f.direction == FVGDirection.BULLISH)
            top = f.original_top
            bot = f.original_bottom

            # 1. Bias direction filter
            if is_bull and bias != "BULLISH": continue
            if not is_bull and bias != "BEARISH": continue

            # 2. Beyond Asian Range
            if is_bull and top >= asian_low: continue
            if not is_bull and bot <= asian_high: continue

            # 3. Premium / Discount
            if is_bull and top > eq500: continue
            if not is_bull and bot < eq500: continue

            f_time = f.time_formation
            f_time_str = datetime.fromtimestamp(f_time, tz=timezone.utc).strftime("%Y.%m.%d %H:%M") if isinstance(f.time_formation, (int, float, np.integer, np.floating)) else str(f.time_formation)

            qualifying_python_zones.append({
                "Symbol": sym,
                "EvalDate": d_str,
                "Type": "FVG",
                "Timeframe": tf_str,
                "Direction": "BULLISH" if is_bull else "BEARISH",
                "BarTime": f_time_str,
                "Top": round(top, 5),
                "Bottom": round(bot, 5),
                "Status": f.status.value,
                "AsianHigh": round(asian_high, 5),
                "AsianLow": round(asian_low, 5),
                "EQ500": round(eq500, 5)
            })

df_res = pd.DataFrame(qualifying_python_zones)
print(f"Total Qualifying Python Zones across 30 cases: {len(df_res)}")
if len(df_res) > 0:
    print(df_res.to_string())
    df_res.to_csv(r"D:\Quant Modle\m4_qualifying_python_zones.csv", index=False)
