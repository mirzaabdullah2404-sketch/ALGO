import sys
sys.path.insert(0, ".")
sys.stdout.reconfigure(encoding="utf-8")
import pandas as pd
import numpy as np
import MetaTrader5 as mt5
from datetime import datetime, timezone, timedelta

from Scripts.test_manual_swings import extract_swings_manual

mt5.initialize()

m41_df = pd.read_csv("m41_parity_python.csv")

target_cases = [
    ("EURUSD", "2026.03.18 07:00"),
    ("EURUSD", "2026.09.16 07:00"),
    ("GBPUSD", "2026.01.14 07:00")
]

for sym, dt_str in target_cases:
    row = m41_df[(m41_df["Symbol"] == sym) & (m41_df["EvalDate"] == dt_str)].iloc[0]
    bias = row["Bias"]
    eq500 = float(row["EQ500"])
    
    dt = datetime.strptime(dt_str, "%Y.%m.%d %H:%M").replace(tzinfo=timezone.utc)
    closed_dt = dt - timedelta(seconds=1)
    
    rates_15m = mt5.copy_rates_from(sym, mt5.TIMEFRAME_M15, closed_dt, 16)
    df_15m = pd.DataFrame(rates_15m)
    asian_high = float(df_15m["high"].max())
    asian_low = float(df_15m["low"].min())
    
    pip_val = 0.01 if "JPY" in sym else 0.0001
    min_size_price = (4.0 if "JPY" in sym else 3.0) * pip_val
    
    print("\n" + "=" * 90)
    print(f"SYMBOL: {sym} | EVAL DATE: {dt_str}")
    print(f"M3 BIAS: {bias} | ASIAN RANGE: {asian_low:.5f} - {asian_high:.5f} | 50% EQ: {eq500:.5f}")
    print("=" * 90)
    
    all_zones = []
    
    for tf_str, tf_mt5 in [("2H", mt5.TIMEFRAME_H2), ("1H", mt5.TIMEFRAME_H1)]:
        rates = mt5.copy_rates_from(sym, tf_mt5, closed_dt, 200)
        df = pd.DataFrame(rates)
        n = len(df)
        
        # --- A. FVG Detection (Python 4.3 parity) ---
        swings5 = extract_swings_manual(df, 5)
        swing_indices = {s["idx"]: s["type"] for s in swings5}
        
        raw_fvgs = []
        for i in range(2, n):
            h_i, l_i = df["high"].iloc[i], df["low"].iloc[i]
            h_i2, l_i2 = df["high"].iloc[i-2], df["low"].iloc[i-2]
            is_bull = (l_i > h_i2)
            is_bear = (h_i < l_i2)
            if not is_bull and not is_bear: continue
            top = l_i if is_bull else l_i2
            bot = h_i2 if is_bull else h_i
            if top <= bot: continue
            raw_fvgs.append({
                "idxFormation": i, "idxStart": i - 2, "isBullish": is_bull,
                "top": top, "bottom": bot, "ceMid": (top + bot) / 2.0, "time": df["time"].iloc[i]
            })
            
        if len(raw_fvgs) > 0:
            clusters = []
            curr_clust = [raw_fvgs[0]]
            for j in range(1, len(raw_fvgs)):
                prev_f = curr_clust[-1]
                curr_f = raw_fvgs[j]
                same_dir = (prev_f["isBullish"] == curr_f["isBullish"])
                gap = curr_f["idxFormation"] - prev_f["idxFormation"]
                close_enough = (gap <= 3)
                has_opp = False
                if same_dir and close_enough:
                    opp_t = "LOW" if curr_f["isBullish"] else "HIGH"
                    for idx_b in range(prev_f["idxFormation"] + 1, curr_f["idxFormation"]):
                        if idx_b in swing_indices and swing_indices[idx_b] == opp_t:
                            has_opp = True
                            break
                if same_dir and close_enough and not has_opp:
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
                    swing_low_p = leg_lows[-1]["price"] if leg_lows else float(df["low"].iloc[max(0, c_start-20):c_start+1].min())
                    swing_high_p = leg_highs[0]["price"] if leg_highs else float(df["high"].iloc[c_start:min(n, c_end+20)].max())
                    rng = swing_high_p - swing_low_p
                    if rng <= 0:
                        ote_filtered.extend(clust)
                        continue
                    ote_low = swing_high_p - 0.79 * rng
                    ote_high = swing_high_p - 0.62 * rng
                else:
                    leg_highs = [s for s in swings5 if s["type"] == "HIGH" and s["idx"] <= c_start]
                    leg_lows = [s for s in swings5 if s["type"] == "LOW" and s["idx"] >= c_start]
                    swing_high_p = leg_highs[-1]["price"] if leg_highs else float(df["high"].iloc[max(0, c_start-20):c_start+1].max())
                    swing_low_p = leg_lows[0]["price"] if leg_lows else float(df["low"].iloc[c_start:min(n, c_end+20)].min())
                    rng = swing_high_p - swing_low_p
                    if rng <= 0:
                        ote_filtered.extend(clust)
                        continue
                    ote_low = swing_low_p + 0.62 * rng
                    ote_high = swing_low_p + 0.79 * rng
                    
                kept_in_c = [f for f in clust if f["bottom"] <= ote_high and f["top"] >= ote_low]
                if not kept_in_c and clust:
                    ote_mid = (ote_low + ote_high) / 2.0
                    kept_in_c.append(min(clust, key=lambda f: abs(f["ceMid"] - ote_mid)))
                ote_filtered.extend(kept_in_c)
                
            for f in ote_filtered:
                is_bull = f["isBullish"]
                top = f["top"]
                bot = f["bottom"]
                ce_mid = f["ceMid"]
                act_top = top
                act_bot = bot
                st = "FRESH"
                invalidated = False
                for k in range(f["idxFormation"] + 1, n):
                    bar_h, bar_l = float(df["high"].iloc[k]), float(df["low"].iloc[k])
                    if is_bull:
                        if bar_l <= bot: invalidated = True; break
                        if bar_l < act_top:
                            act_top = bar_l
                            st = "REMAINING_WEAK" if act_top < ce_mid else "REMAINING_STRONG_POI"
                    else:
                        if bar_h >= top: invalidated = True; break
                        if bar_h > act_bot:
                            act_bot = bar_h
                            st = "REMAINING_WEAK" if act_bot > ce_mid else "REMAINING_STRONG_POI"
                if not invalidated:
                    pass_bias = (is_bull and bias == "BULLISH") or (not is_bull and bias == "BEARISH")
                    pass_asian = (top < asian_low) if is_bull else (bot > asian_high)
                    pass_pd = (top <= eq500) if is_bull else (bot >= eq500)
                    all_zones.append({
                        "Type": "FVG", "TF": tf_str, "Dir": "BULLISH" if is_bull else "BEARISH",
                        "BarTime": datetime.fromtimestamp(f["time"], tz=timezone.utc).strftime("%Y.%m.%d %H:%M"),
                        "Top": top, "Bottom": bot, "SizePips": (top - bot) / pip_val, "Status": st,
                        "PassBias": pass_bias, "PassAsian": pass_asian, "PassPD": pass_pd,
                        "PassAll": pass_bias and pass_asian and pass_pd
                    })
                    
        # --- B. Breakers ---
        # (Using BreakerBlockMapper direct call)
        sys.path.insert(0, r"C:\Users\Mirza Abdullah\.gemini\antigravity\scratch\quant_trading_system")
        from Module_4_2_BreakerBlock import BreakerBlockMapper
        bb_mapper = BreakerBlockMapper(show_invalidated=False)
        bb_res = bb_mapper.detect_breaker_blocks(df)
        for b in bb_res.active_breakers:
            is_bull = (b.breaker_type.value == "BULLISH")
            pass_bias = (is_bull and bias == "BULLISH") or (not is_bull and bias == "BEARISH")
            pass_asian = (b.zone_top < asian_low) if is_bull else (b.zone_bottom > asian_high)
            pass_pd = (b.zone_top <= eq500) if is_bull else (b.zone_bottom >= eq500)
            all_zones.append({
                "Type": "BREAKER", "TF": tf_str, "Dir": b.breaker_type.value,
                "BarTime": datetime.fromtimestamp(b.anchor_candle_time, tz=timezone.utc).strftime("%Y.%m.%d %H:%M"),
                "Top": b.zone_top, "Bottom": b.zone_bottom, "SizePips": (b.zone_top - b.zone_bottom) / pip_val,
                "Status": b.status.value, "PassBias": pass_bias, "PassAsian": pass_asian, "PassPD": pass_pd,
                "PassAll": pass_bias and pass_asian and pass_pd
            })
            
        # --- C. Order Blocks (OB) ---
        for i in range(2, n - 2):
            is_bull_ob = (df["close"].iloc[i] < df["open"].iloc[i] and df["close"].iloc[i+1] > df["high"].iloc[i] and df["close"].iloc[i+2] > df["high"].iloc[i])
            is_bear_ob = (df["close"].iloc[i] > df["open"].iloc[i] and df["close"].iloc[i+1] < df["low"].iloc[i] and df["close"].iloc[i+2] < df["low"].iloc[i])
            if not is_bull_ob and not is_bear_ob: continue
            is_bull = is_bull_ob
            top = float(df["high"].iloc[i])
            bot = float(df["low"].iloc[i])
            invalidated = False
            status = "UNMITIGATED"
            for k in range(i + 2, n):
                if is_bull:
                    if df["close"].iloc[k] < bot: invalidated = True; break
                    if df["low"].iloc[k] <= top: status = "TAPPED"
                else:
                    if df["close"].iloc[k] > top: invalidated = True; break
                    if df["high"].iloc[k] >= bot: status = "TAPPED"
            if not invalidated:
                pass_bias = (is_bull and bias == "BULLISH") or (not is_bull and bias == "BEARISH")
                pass_asian = (top < asian_low) if is_bull else (bot > asian_high)
                pass_pd = (top <= eq500) if is_bull else (bot >= eq500)
                # Rule 3: For spec-defined types, accept only UNMITIGATED before Kill Zone
                pass_all = pass_bias and pass_asian and pass_pd and (status == "UNMITIGATED")
                all_zones.append({
                    "Type": "ORDER_BLOCK", "TF": tf_str, "Dir": "BULLISH" if is_bull else "BEARISH",
                    "BarTime": datetime.fromtimestamp(df["time"].iloc[i], tz=timezone.utc).strftime("%Y.%m.%d %H:%M"),
                    "Top": top, "Bottom": bot, "SizePips": (top - bot) / pip_val, "Status": status,
                    "PassBias": pass_bias, "PassAsian": pass_asian, "PassPD": pass_pd, "PassAll": pass_all
                })
                
        # --- D. iFVG ---
        for i in range(2, n):
            is_bull_ifvg = (df["high"].iloc[i] < df["low"].iloc[i-2])
            is_bear_ifvg = (df["low"].iloc[i] > df["high"].iloc[i-2])
            if not is_bull_ifvg and not is_bear_ifvg: continue
            is_bull = is_bull_ifvg
            top = float(df["low"].iloc[i-2]) if is_bull else float(df["low"].iloc[i])
            bot = float(df["high"].iloc[i]) if is_bull else float(df["high"].iloc[i-2])
            size = top - bot
            # Rule 4: Apply per-symbol minimum size to iFVG
            if size < min_size_price: continue
            closed_through = -1
            for k in range(i + 1, n):
                if is_bull and df["close"].iloc[k] > top: closed_through = k; break
                elif not is_bull and df["close"].iloc[k] < bot: closed_through = k; break
            if closed_through != -1:
                invalidated = False
                status = "UNMITIGATED"
                for k in range(closed_through + 1, n):
                    if is_bull:
                        if df["close"].iloc[k] < bot: invalidated = True; break
                        if df["low"].iloc[k] <= top: status = "TAPPED"
                    else:
                        if df["close"].iloc[k] > top: invalidated = True; break
                        if df["high"].iloc[k] >= bot: status = "TAPPED"
                if not invalidated:
                    pass_bias = (is_bull and bias == "BULLISH") or (not is_bull and bias == "BEARISH")
                    pass_asian = (top < asian_low) if is_bull else (bot > asian_high)
                    pass_pd = (top <= eq500) if is_bull else (bot >= eq500)
                    pass_all = pass_bias and pass_asian and pass_pd and (status == "UNMITIGATED")
                    all_zones.append({
                        "Type": "IFVG", "TF": tf_str, "Dir": "BULLISH" if is_bull else "BEARISH",
                        "BarTime": datetime.fromtimestamp(df["time"].iloc[i], tz=timezone.utc).strftime("%Y.%m.%d %H:%M"),
                        "Top": top, "Bottom": bot, "SizePips": (top - bot) / pip_val, "Status": status,
                        "PassBias": pass_bias, "PassAsian": pass_asian, "PassPD": pass_pd, "PassAll": pass_all
                    })

    df_res = pd.DataFrame(all_zones)
    # Print qualifying first, then others
    print(f"Total Zones Found: {len(df_res)} | Qualifying Zones (PassAll=True): {len(df_res[df_res['PassAll']])}")
    cols = ["Type", "Dir", "TF", "BarTime", "Top", "Bottom", "SizePips", "Status", "PassBias", "PassAsian", "PassPD", "PassAll"]
    print(df_res[cols].to_string())
