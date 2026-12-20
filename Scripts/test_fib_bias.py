import sys
import os
from datetime import datetime, timezone, timedelta
import pandas as pd
import numpy as np
import MetaTrader5 as mt5

sys.path.insert(0, r"D:\Quant Modle")
sys.path.insert(0, r"C:\Users\Mirza Abdullah\.gemini\antigravity\scratch\quant_trading_system")

from m3_trend.domain import TrendBias, StructureType, TimeframeStructure
from m3_trend.smc_engine import evaluate_single_timeframe
from m3_trend.trend_analyzer import DirectionalBiasFilter
from Module_4_1_Fibonacci import Module41FibonacciEngine, MarketBias
from src.modules.module_1_structure.structure_engine import MarketStructureEngine

if not mt5.initialize():
    print("MT5 Init failed")
    sys.exit(1)

sym = "EURUSD"
d_str = "2026.01.14 07:00"
dt = datetime.strptime(d_str, "%Y.%m.%d %H:%M").replace(tzinfo=timezone.utc)
closed_dt = dt - timedelta(seconds=1)

rates_2h = mt5.copy_rates_from(sym, mt5.TIMEFRAME_H2, closed_dt, 200)
df_2h = pd.DataFrame(rates_2h)
res_2h = evaluate_single_timeframe(df_2h, "2H")

rates_1h = mt5.copy_rates_from(sym, mt5.TIMEFRAME_H1, closed_dt, 200)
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
print(f"M3 Waterfall: {sym} {d_str} -> active_tf={active_tf}, overall_bias={overall_bias.value}")

active_df = df_2h if active_tf == "2H" else df_1h
swings, _ = MarketStructureEngine.extract_macro_swings(active_df, order=8, min_atr_mult=1.5)
last_bos, last_mss, _, _ = MarketStructureEngine.detect_bos_and_mss(active_df, swings, active_tf)
bos_events = [last_bos] if last_bos["occurred"] or last_bos["price"] else []
mss_events = [last_mss] if last_mss["occurred"] or last_mss["price"] else []

# Test calling calculate_fib with explicit bias
# In calculate_fib, let's see how it behaves if bias is set to MarketBias.BULLISH vs inferred
print(f"last_bos: {last_bos}")
print(f"last_mss: {last_mss}")
fib_default = Module41FibonacciEngine.calculate_fib(active_df, swings, bos_events, mss_events)
print(f"Default fib bias: {fib_default.bias.value}")

# What if we pass the overall_bias?
m_bias = MarketBias.BULLISH if overall_bias.value == "BULLISH" else MarketBias.BEARISH
high_swings = [s for s in swings if s.swing_type == "HIGH"]
low_swings = [s for s in swings if s.swing_type == "LOW"]
print(f"Total swings: {len(swings)}, highs: {len(high_swings)}, lows: {len(low_swings)}")
print(f"Recent high: {high_swings[-1].price} at {high_swings[-1].time}")
print(f"Recent low: {low_swings[-1].price} at {low_swings[-1].time}")
