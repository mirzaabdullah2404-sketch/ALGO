import sys
import os
from pathlib import Path
from datetime import datetime, timezone, timedelta
import pandas as pd
import numpy as np

sys.path.insert(0, r"d:\Quant Modle")
sys.path.insert(0, r"C:\Users\Mirza Abdullah\.gemini\antigravity\scratch\quant_trading_system")

import MetaTrader5 as mt5
from m3_trend.domain import TrendBias, StructureType, TimeframeStructure
from m3_trend.smc_engine import evaluate_single_timeframe
from m3_trend.trend_analyzer import DirectionalBiasFilter
from Module_4_1_Fibonacci import Module41FibonacciEngine, MarketBias
from src.modules.module_1_structure.structure_engine import MarketStructureEngine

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
        dt = datetime.strptime(d_str, "%Y.%m.%d %H:%M").replace(tzinfo=timezone.utc)
        closed_dt = dt - timedelta(seconds=1)

        # 1. Evaluate 2H & 1H via M3
        rates_2h = mt5.copy_rates_from(sym, mt5.TIMEFRAME_H2, closed_dt, lookback)
        df_2h = pd.DataFrame(rates_2h)
        res_2h = evaluate_single_timeframe(df_2h, "2H")

        rates_1h = mt5.copy_rates_from(sym, mt5.TIMEFRAME_H1, closed_dt, lookback)
        df_1h = pd.DataFrame(rates_1h)
        res_1h = evaluate_single_timeframe(df_1h, "1H")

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

        overall_bias, active_tf, _, _, _, _ = DirectionalBiasFilter.evaluate_waterfall(h2_struct, h1_struct)

        active_df = df_2h if active_tf == "2H" else df_1h
        active_struct = h2_struct if active_tf == "2H" else h1_struct
        target_bias = MarketBias.BULLISH if active_struct.trend.value in ["BULLISH", "STRONG_BULLISH"] else MarketBias.BEARISH

        swings, _ = MarketStructureEngine.extract_macro_swings(active_df, order=8, min_atr_mult=1.5)
        last_bos, last_mss, _, _ = MarketStructureEngine.detect_bos_and_mss(active_df, swings, active_tf)

        # Build events strictly matching the M3 active structure bias
        mss_occurred = "CHOCH" in active_struct.latest_structure.value
        if mss_occurred:
            mss_idx = last_mss.get("index", len(active_df) - 1) if last_mss else len(active_df) - 1
            mss_events = [{
                "occurred": True,
                "type": target_bias.value,
                "bias": target_bias,
                "index": mss_idx,
                "price": float(active_struct.swing_low if target_bias == MarketBias.BULLISH else active_struct.swing_high),
            }]
            bos_events = []
        else:
            bos_idx = last_bos.get("index", len(active_df) - 1) if last_bos else len(active_df) - 1
            bos_events = [{
                "occurred": True,
                "type": target_bias.value,
                "bias": target_bias,
                "index": bos_idx,
                "price": float(last_bos.get("price", 0.0) if last_bos else 0.0),
            }]
            mss_events = []

        # Call UNTOUCHED calculate_fib with no extra arguments!
        fib = Module41FibonacciEngine.calculate_fib(active_df, swings, bos_events, mss_events)
        curr_p = float(active_df["close"].iloc[-1])
        zone = fib.get_macro_zone(curr_p)

        origin_dt_str = datetime.fromtimestamp(fib.origin_time, tz=timezone.utc).strftime("%Y.%m.%d %H:%M") if isinstance(fib.origin_time, (int, float, np.integer, np.floating)) else str(fib.origin_time)
        exh_dt_str = datetime.fromtimestamp(fib.exhaustion_time, tz=timezone.utc).strftime("%Y.%m.%d %H:%M") if isinstance(fib.exhaustion_time, (int, float, np.integer, np.floating)) else str(fib.exhaustion_time)

        records.append({
            "Symbol": sym,
            "EvalDate": d_str,
            "ActiveTF": active_tf,
            "Bias": fib.bias.value,
            "OriginPrice": round(fib.origin_100, 5),
            "OriginTime": origin_dt_str,
            "ExhaustionPrice": round(fib.exhaustion_000, 5),
            "ExhaustionTime": exh_dt_str,
            "Fib236": round(fib.fib_236, 5),
            "Fib382": round(fib.fib_382, 5),
            "EQ500": round(fib.eq_500, 5),
            "Fib618": round(fib.entry_618, 5),
            "Fib650": round(fib.pocket_650, 5),
            "OTE705": round(fib.ote_705, 5),
            "Floor786": round(fib.deep_786, 5),
            "PocketMin": round(fib.golden_pocket_min, 5),
            "PocketMax": round(fib.golden_pocket_max, 5),
            "MacroZone": zone.value
        })

out_df = pd.DataFrame(records)
out_csv = r"d:\Quant Modle\m41_parity_python.csv"
out_df.to_csv(out_csv, index=False)
print(f"[SUCCESS] Python Module 4.1 Parity CSV written to: {out_csv}")
print(out_df.head(10))
