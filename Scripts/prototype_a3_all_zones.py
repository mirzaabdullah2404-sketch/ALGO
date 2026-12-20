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

py_fvg_expected = py_expected_df[py_expected_df["Type"] == "FVG"]
py_brk_expected = py_expected_df[py_expected_df["Type"] == "BREAKER"]

# Let's run pure FVG detection matching Python Module_4_3_FVG.py
fvg_results = []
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
        
        # 1. Swings with length 5 for FVG
        swings5 = extract_swings_manual(df, 5)
        swing_indices = {s["idx"]: s["type"] for s in swings5}
        
        # Scan raw FVGs
        raw_fvgs = []
        for i in range(2, n):
            h_i, l_i = df["high"].iloc[i], df["low"].iloc[i]
            h_i2, l_i2 = df["high"].iloc[i-2], df["low"].iloc[i-2]
            
            is_bull = (l_i > h_i2)
            is_bear = (h_i < l_i2)
            if not is_bull and not is_bear:
                continue
            
            top = l_i if is_bull else l_i2
            bot = h_i2 if is_bull else h_i
            if top <= bot:
                continue
                
            raw_fvgs.append({
                "idxFormation": i,
                "idxStart": i - 2,
                "isBullish": is_bull,
                "top": top,
                "bottom": bot,
                "ceMid": (top + bot) / 2.0,
                "timeFormation": df["time"].iloc[i]
            })
            
        # Cluster & OTE filter
        if len(raw_fvgs) == 0:
            clusters = []
        else:
            clusters = []
            curr_clust = [raw_fvgs[0]]
            for j in range(1, len(raw_fvgs)):
                prev_f = curr_clust[-1]
                curr_f = raw_fvgs[j]
                
                same_dir = (prev_f["isBullish"] == curr_f["isBullish"])
                gap = curr_f["idxFormation"] - prev_f["idxFormation"]
                close_enough = (gap <= 3)
                
                has_opposing = False
                if same_dir and close_enough:
                    opp_type = "LOW" if curr_f["isBullish"] else "HIGH"
                    for idx_b in range(prev_f["idxFormation"] + 1, curr_f["idxFormation"]):
                        if idx_b in swing_indices and swing_indices[idx_b] == opp_type:
                            has_opposing = True
                            break
                            
                if same_dir and close_enough and not has_opposing:
                    curr_clust.append(curr_f)
                else:
                    clusters.append(curr_clust)
                    curr_clust = [curr_f]
            clusters.append(curr_clust)
            
        ote_filtered = []
        for clust in clusters:
            if len(clust) == 1:
                ote_filtered.append(clust[0])
                continue
                
            is_bull = clust[0]["isBullish"]
            c_start = clust[0]["idxStart"]
            c_end = clust[-1]["idxFormation"]
            
            if is_bull:
                leg_lows = [s for s in swings5 if s["type"] == "LOW" and s["idx"] <= c_start]
                leg_highs = [s for s in swings5 if s["type"] == "HIGH" and s["idx"] >= c_start]
                
                if not leg_lows:
                    s_start = max(0, c_start - 20)
                    swing_low_p = float(df["low"].iloc[s_start:c_start + 1].min())
                else:
                    swing_low_p = leg_lows[-1]["price"]
                    
                if not leg_highs:
                    s_end = min(n, c_end + 20)
                    swing_high_p = float(df["high"].iloc[c_start:s_end].max())
                else:
                    swing_high_p = leg_highs[0]["price"]
                    
                rng = swing_high_p - swing_low_p
                if rng <= 0:
                    ote_filtered.extend(clust)
                    continue
                    
                ote_low = swing_high_p - 0.79 * rng
                ote_high = swing_high_p - 0.62 * rng
            else:
                leg_highs = [s for s in swings5 if s["type"] == "HIGH" and s["idx"] <= c_start]
                leg_lows = [s for s in swings5 if s["type"] == "LOW" and s["idx"] >= c_start]
                
                if not leg_highs:
                    s_start = max(0, c_start - 20)
                    swing_high_p = float(df["high"].iloc[s_start:c_start + 1].max())
                else:
                    swing_high_p = leg_highs[-1]["price"]
                    
                if not leg_lows:
                    s_end = min(n, c_end + 20)
                    swing_low_p = float(df["low"].iloc[c_start:s_end].min())
                else:
                    swing_low_p = leg_lows[0]["price"]
                    
                rng = swing_high_p - swing_low_p
                if rng <= 0:
                    ote_filtered.extend(clust)
                    continue
                    
                ote_low = swing_low_p + 0.62 * rng
                ote_high = swing_low_p + 0.79 * rng
                
            kept_in_c = []
            for f in clust:
                overlaps = (f["bottom"] <= ote_high) and (f["top"] >= ote_low)
                if overlaps:
                    kept_in_c.append(f)
                    
            if not kept_in_c and clust:
                ote_mid = (ote_low + ote_high) / 2.0
                closest = min(clust, key=lambda f: abs(f["ceMid"] - ote_mid))
                kept_in_c.append(closest)
                
            ote_filtered.extend(kept_in_c)
            
        # Lifecycle for FVGs
        for f in ote_filtered:
            is_bull = f["isBullish"]
            orig_top = f["top"]
            orig_bot = f["bottom"]
            ce_mid = f["ceMid"]
            act_top = orig_top
            act_bot = orig_bot
            status = "FRESH"
            invalidated = False
            
            for k in range(f["idxFormation"] + 1, n):
                bar_h = float(df["high"].iloc[k])
                bar_l = float(df["low"].iloc[k])
                
                if is_bull:
                    if bar_l <= orig_bot:
                        invalidated = True
                        break
                    if bar_l < act_top:
                        act_top = bar_l
                        if act_top < ce_mid:
                            status = "REMAINING_WEAK"
                        else:
                            status = "REMAINING_STRONG_POI"
                else:
                    if bar_h >= orig_top:
                        invalidated = True
                        break
                    if bar_h > act_bot:
                        act_bot = bar_h
                        if act_bot > ce_mid:
                            status = "REMAINING_WEAK"
                        else:
                            status = "REMAINING_STRONG_POI"
                            
            if invalidated:
                continue
                
            # Filters: Bias, Beyond Asian, Prem/Disc
            if is_bull and bias != "BULLISH": continue
            if not is_bull and bias != "BEARISH": continue
            
            if is_bull and orig_top >= asian_low: continue
            if not is_bull and orig_bot <= asian_high: continue
            
            if is_bull and orig_top > eq500: continue
            if not is_bull and orig_bot < eq500: continue
            
            t_str = datetime.fromtimestamp(f["timeFormation"], tz=timezone.utc).strftime("%Y.%m.%d %H:%M")
            fvg_results.append({
                "Symbol": sym,
                "EvalDate": d_str,
                "Type": "FVG",
                "Timeframe": tf_str,
                "Direction": "BULLISH" if is_bull else "BEARISH",
                "BarTime": t_str,
                "Top": round(orig_top, 5),
                "Bottom": round(orig_bot, 5),
                "Status": status
            })

df_fvg_sim = pd.DataFrame(fvg_results)
print(f"Total simulated FVGs: {len(df_fvg_sim)}")
print(f"Expected Python FVGs: {len(py_fvg_expected)}")

# Check parity
merged_fvg = pd.merge(py_fvg_expected, df_fvg_sim, on=["Symbol", "EvalDate", "Timeframe", "BarTime"], how="outer", suffixes=("_exp", "_sim"))
matched = merged_fvg[merged_fvg["Top_exp"].notna() & merged_fvg["Top_sim"].notna()]
print(f"Exact FVG matches: {len(matched)} / {len(py_fvg_expected)}")
