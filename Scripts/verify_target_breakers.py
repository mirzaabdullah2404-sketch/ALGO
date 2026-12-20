import sys
sys.path.insert(0, ".")
sys.stdout.reconfigure(encoding="utf-8")
import pandas as pd
import numpy as np
import MetaTrader5 as mt5
from datetime import datetime, timezone, timedelta

from Scripts.test_manual_swings import extract_swings_manual

mt5.initialize()
m41_df = pd.read_csv(r"D:\Quant Modle\m41_parity_python.csv")
py_expected_df = pd.read_csv(r"D:\Quant Modle\m4_qualifying_python_zones.csv")
py_brk_expected = py_expected_df[py_expected_df["Type"] == "BREAKER"]

breaker_results = []

for idx, row in m41_df.iterrows():
    sym = row["Symbol"]
    d_str = row["EvalDate"]
    bias = row["Bias"]
    eq500 = float(row["EQ500"])
    
    dt = datetime.strptime(d_str, "%Y.%m.%d %H:%M").replace(tzinfo=timezone.utc)
    closed_dt = dt - timedelta(seconds=1)
    
    rates_15m = mt5.copy_rates_from(sym, mt5.TIMEFRAME_M15, closed_dt, 16)
    df_15m = pd.DataFrame(rates_15m)
    asian_high = float(df_15m["high"].max())
    asian_low = float(df_15m["low"].min())
    
    for tf_str, tf_mt5 in [("2H", mt5.TIMEFRAME_H2), ("1H", mt5.TIMEFRAME_H1)]:
        rates = mt5.copy_rates_from(sym, tf_mt5, closed_dt, 200)
        df = pd.DataFrame(rates)
        n = len(df)
        
        # Breaker swings length 2
        swings2 = extract_swings_manual(df, 2)
        candle_bodies = np.abs(df["close"].to_numpy() - df["open"].to_numpy())
        
        all_breakers = []
        for i in range(len(swings2) - 2):
            s1, s2, s3 = swings2[i], swings2[i+1], swings2[i+2]
            
            # Case A: Bullish Breaker (S1=LOW, S2=HIGH, S3=LOW where S3 < S1)
            if s1["type"] == "LOW" and s2["type"] == "HIGH" and s3["type"] == "LOW":
                l_prior_low = s1["price"]
                l_origin_low = s3["price"]
                if l_origin_low >= l_prior_low:
                    continue
                h_idx = s2["idx"]
                l_prior_idx = s1["idx"]
                l_orig_idx = s3["idx"]
                if (h_idx - l_prior_idx < 2) or (l_orig_idx - h_idx < 2):
                    continue
                    
                h1_open = float(df["open"].iloc[h_idx])
                h1_close = float(df["close"].iloc[h_idx])
                h1_high = float(df["high"].iloc[h_idx])
                h1_body_top = max(h1_open, h1_close)
                h1_body_bottom = min(h1_open, h1_close)
                sweep_range = h1_high - l_origin_low
                cap_bottom = h1_body_top - 0.35 * sweep_range
                
                cluster_indices = [h_idx]
                curr = h_idx - 1
                max_add = 3
                while curr > l_prior_idx and max_add > 0:
                    c_open = float(df["open"].iloc[curr])
                    c_close = float(df["close"].iloc[curr])
                    c_top = max(c_open, c_close)
                    c_bot = min(c_open, c_close)
                    if c_top >= h1_body_bottom and c_bot >= cap_bottom:
                        cluster_indices.append(curr)
                        max_add -= 1
                        curr -= 1
                    else:
                        break
                        
                curr = h_idx + 1
                max_add = 3
                while curr < l_orig_idx and max_add > 0:
                    c_open = float(df["open"].iloc[curr])
                    c_close = float(df["close"].iloc[curr])
                    if c_close <= c_open: # bearish reversal candle
                        c_bot = min(c_open, c_close)
                        if c_bot >= cap_bottom:
                            if curr not in cluster_indices:
                                cluster_indices.append(curr)
                                max_add -= 1
                            curr += 1
                        else:
                            break
                    else:
                        break
                        
                if len(cluster_indices) < 2 and h_idx - 1 > l_prior_idx:
                    cp_open = float(df["open"].iloc[h_idx - 1])
                    cp_close = float(df["close"].iloc[h_idx - 1])
                    cp_top = max(cp_open, cp_close)
                    cp_bot = min(cp_open, cp_close)
                    if cp_top >= h1_body_bottom and cp_bot <= h1_body_top and cp_bot >= cap_bottom:
                        cluster_indices.append(h_idx - 1)
                        
                cluster_indices.sort()
                
                start_k = cluster_indices[0]
                end_k = cluster_indices[-1]
                cluster_high = max(float(df["high"].iloc[k]) for k in cluster_indices)
                
                before_start = max(0, start_k - 3)
                if before_start < start_k:
                    prior_highs = [float(df["high"].iloc[k]) for k in range(before_start, start_k)]
                    if cluster_high < max(prior_highs):
                        continue
                        
                after_end = min(n, end_k + 3)
                if end_k + 1 < after_end:
                    post_highs = [float(df["high"].iloc[k]) for k in range(end_k + 1, after_end)]
                    if cluster_high < max(post_highs):
                        continue
                        
                raw_top = max(max(float(df["open"].iloc[k]), float(df["close"].iloc[k])) for k in cluster_indices)
                raw_bot = min(min(float(df["open"].iloc[k]), float(df["close"].iloc[k])) for k in cluster_indices)
                
                zone_top = raw_top
                zone_bottom = max(raw_bot, cap_bottom)
                if zone_top <= zone_bottom:
                    zone_bottom = min(h1_body_bottom, zone_top - (h1_body_top - cap_bottom) * 0.5)
                    
                anchor_idx = min(cluster_indices)
                anchor_time = df["time"].iloc[anchor_idx]
                zone_height = zone_top - zone_bottom
                
                break_idx = None
                aborted = False
                for k in range(l_orig_idx + 1, n):
                    candle_low = float(df["low"].iloc[k])
                    candle_close = float(df["close"].iloc[k])
                    if candle_low < l_origin_low:
                        aborted = True
                        break
                    if candle_close >= zone_top + 0.15 * zone_height:
                        start_roll = max(0, k - 20)
                        mean_body_20 = float(np.mean(candle_bodies[start_roll:k])) if k > start_roll else 0.0
                        if candle_bodies[k] >= 0.8 * mean_body_20:
                            break_idx = k
                            break
                            
                if aborted or break_idx is None:
                    continue
                    
                all_breakers.append({
                    "isBullish": True,
                    "top": zone_top,
                    "bottom": zone_bottom,
                    "anchor_idx": anchor_idx,
                    "anchor_time": anchor_time,
                    "break_idx": break_idx
                })
                
            # Case B: Bearish Breaker (S1=HIGH, S2=LOW, S3=HIGH where S3 > S1)
            elif s1["type"] == "HIGH" and s2["type"] == "LOW" and s3["type"] == "HIGH":
                h_prior_high = s1["price"]
                h_origin_high = s3["price"]
                if h_origin_high <= h_prior_high:
                    continue
                l_idx = s2["idx"]
                h_prior_idx = s1["idx"]
                h_orig_idx = s3["idx"]
                if (l_idx - h_prior_idx < 2) or (h_orig_idx - l_idx < 2):
                    continue
                    
                l1_open = float(df["open"].iloc[l_idx])
                l1_close = float(df["close"].iloc[l_idx])
                l1_low = float(df["low"].iloc[l_idx])
                l1_body_bottom = min(l1_open, l1_close)
                l1_body_top = max(l1_open, l1_close)
                sweep_range = h_origin_high - l1_low
                cap_top = l1_body_bottom + 0.35 * sweep_range
                
                cluster_indices = [l_idx]
                curr = l_idx - 1
                max_add = 3
                while curr > h_prior_idx and max_add > 0:
                    c_open = float(df["open"].iloc[curr])
                    c_close = float(df["close"].iloc[curr])
                    c_top = max(c_open, c_close)
                    c_bot = min(c_open, c_close)
                    if c_bot <= l1_body_top and c_top <= cap_top:
                        cluster_indices.append(curr)
                        max_add -= 1
                        curr -= 1
                    else:
                        break
                        
                curr = l_idx + 1
                max_add = 3
                while curr < h_orig_idx and max_add > 0:
                    c_open = float(df["open"].iloc[curr])
                    c_close = float(df["close"].iloc[curr])
                    if c_close >= c_open: # bullish bounce candle
                        c_top = max(c_open, c_close)
                        if c_top <= cap_top:
                            if curr not in cluster_indices:
                                cluster_indices.append(curr)
                                max_add -= 1
                            curr += 1
                        else:
                            break
                    else:
                        break
                        
                if len(cluster_indices) < 2 and l_idx - 1 > h_prior_idx:
                    cp_open = float(df["open"].iloc[l_idx - 1])
                    cp_close = float(df["close"].iloc[l_idx - 1])
                    cp_top = max(cp_open, cp_close)
                    cp_bot = min(cp_open, cp_close)
                    if cp_top >= l1_body_bottom and cp_bot <= l1_body_top and cp_top <= cap_top:
                        cluster_indices.append(l_idx - 1)
                        
                cluster_indices.sort()
                
                start_k = cluster_indices[0]
                end_k = cluster_indices[-1]
                cluster_low = min(float(df["low"].iloc[k]) for k in cluster_indices)
                
                before_start = max(0, start_k - 3)
                if before_start < start_k:
                    prior_lows = [float(df["low"].iloc[k]) for k in range(before_start, start_k)]
                    if cluster_low > min(prior_lows):
                        continue
                        
                after_end = min(n, end_k + 3)
                if end_k + 1 < after_end:
                    post_lows = [float(df["low"].iloc[k]) for k in range(end_k + 1, after_end)]
                    if cluster_low > min(post_lows):
                        continue
                        
                raw_top = max(max(float(df["open"].iloc[k]), float(df["close"].iloc[k])) for k in cluster_indices)
                raw_bot = min(min(float(df["open"].iloc[k]), float(df["close"].iloc[k])) for k in cluster_indices)
                
                zone_bottom = raw_bot
                zone_top = min(raw_top, cap_top)
                if zone_top <= zone_bottom:
                    zone_top = max(l1_body_top, zone_bottom + (cap_top - l1_body_bottom) * 0.5)
                    
                anchor_idx = min(cluster_indices)
                anchor_time = df["time"].iloc[anchor_idx]
                zone_height = zone_top - zone_bottom
                
                break_idx = None
                aborted = False
                for k in range(h_orig_idx + 1, n):
                    candle_high = float(df["high"].iloc[k])
                    candle_close = float(df["close"].iloc[k])
                    if candle_high > h_origin_high:
                        aborted = True
                        break
                    if candle_close <= zone_bottom - 0.15 * zone_height:
                        start_roll = max(0, k - 20)
                        mean_body_20 = float(np.mean(candle_bodies[start_roll:k])) if k > start_roll else 0.0
                        if candle_bodies[k] >= 0.8 * mean_body_20:
                            break_idx = k
                            break
                            
                if aborted or break_idx is None:
                    continue
                    
                all_breakers.append({
                    "isBullish": False,
                    "top": zone_top,
                    "bottom": zone_bottom,
                    "anchor_idx": anchor_idx,
                    "anchor_time": anchor_time,
                    "break_idx": break_idx
                })
                
        # Lifecycle and filtering
        for b in all_breakers:
            is_bull = b["isBullish"]
            top = b["top"]
            bot = b["bottom"]
            break_idx = b["break_idx"]
            status = "UNMITIGATED"
            first_tap_idx = None
            invalidated = False
            
            for k in range(break_idx + 1, n):
                bar_h = float(df["high"].iloc[k])
                bar_l = float(df["low"].iloc[k])
                bar_c = float(df["close"].iloc[k])
                
                if is_bull:
                    if bar_c < bot:
                        invalidated = True
                        break
                    if bar_l <= top and bar_h >= bot:
                        status = "MITIGATED"
                        if first_tap_idx is None:
                            first_tap_idx = k
                else:
                    if bar_c > top:
                        invalidated = True
                        break
                    if bar_h >= bot and bar_l <= top:
                        status = "MITIGATED"
                        if first_tap_idx is None:
                            first_tap_idx = k
                            
            if invalidated:
                continue
                
            # Recent window filter
            is_recent_break = (break_idx >= n - 48)
            is_recent_retest = (first_tap_idx is not None and first_tap_idx >= n - 12)
            if not is_recent_break and not is_recent_retest:
                continue
                
            # Filters: Bias, Beyond Asian, Prem/Disc
            if is_bull and bias != "BULLISH": continue
            if not is_bull and bias != "BEARISH": continue
            
            if is_bull and top >= asian_low: continue
            if not is_bull and bot <= asian_high: continue
            
            if is_bull and top > eq500: continue
            if not is_bull and bot < eq500: continue
            
            t_str = datetime.fromtimestamp(b["anchor_time"], tz=timezone.utc).strftime("%Y.%m.%d %H:%M")
            breaker_results.append({
                "Symbol": sym,
                "EvalDate": d_str,
                "Type": "BREAKER",
                "Timeframe": tf_str,
                "Direction": "BULLISH" if is_bull else "BEARISH",
                "BarTime": t_str,
                "Top": round(top, 5),
                "Bottom": round(bot, 5),
                "Status": status
            })

df_brk_sim = pd.DataFrame(breaker_results)
print(f"Total simulated Breakers: {len(df_brk_sim)}")
print(f"Expected Python Breakers: {len(py_brk_expected)}")
print(df_brk_sim.to_string())
print("\nExpected Python Breakers:")
print(py_brk_expected[["Symbol", "EvalDate", "Timeframe", "BarTime", "Top", "Bottom", "Status"]].to_string())
