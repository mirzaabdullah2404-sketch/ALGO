import sys
sys.path.insert(0, ".")
sys.stdout.reconfigure(encoding="utf-8")
import pandas as pd
import numpy as np
import MetaTrader5 as mt5
from datetime import datetime, timezone, timedelta

mt5.initialize()
m41_df = pd.read_csv(r"D:\Quant Modle\m41_parity_python.csv")

# Per-symbol minimum FVG size in pips: EURUSD=3.0, GBPUSD=3.0, USDJPY=4.0
def get_min_fvg_pips(sym):
    return 4.0 if "JPY" in sym else 3.0

ob_all = []
ifvg_all = []
bpr_all = []
nested_fvg_all = []

# For reporting BPR evidence
bpr_opposite_fvg_pairs_total = 0
bpr_overlapping_pairs_total = 0

for idx, row in m41_df.iterrows():
    sym = row["Symbol"]
    d_str = row["EvalDate"]
    bias = row["Bias"]
    eq500 = float(row["EQ500"])
    pip_val = 0.01 if "JPY" in sym else 0.0001
    min_size_price = get_min_fvg_pips(sym) * pip_val
    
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
        
        # 1. OB Scan
        for i in range(2, n - 2):
            if bias == "BULLISH" and df["close"].iloc[i] < df["open"].iloc[i]:
                if df["close"].iloc[i+1] > df["high"].iloc[i] and df["close"].iloc[i+2] > df["high"].iloc[i]:
                    top = float(df["high"].iloc[i])
                    bot = float(df["low"].iloc[i])
                    invalidated = False
                    status = "UNMITIGATED"
                    for k in range(i + 2, n):
                        if df["close"].iloc[k] < bot:
                            invalidated = True
                            break
                        if df["low"].iloc[k] <= top:
                            status = "TAPPED"
                    if not invalidated and top < asian_low and top <= eq500:
                        ob_all.append({
                            "Symbol": sym, "EvalDate": d_str, "TF": tf_str, "Dir": "BULLISH",
                            "BarTime": datetime.fromtimestamp(df["time"].iloc[i], tz=timezone.utc).strftime("%Y.%m.%d %H:%M"),
                            "Top": top, "Bottom": bot, "Status": status
                        })
            elif bias == "BEARISH" and df["close"].iloc[i] > df["open"].iloc[i]:
                if df["close"].iloc[i+1] < df["low"].iloc[i] and df["close"].iloc[i+2] < df["low"].iloc[i]:
                    top = float(df["high"].iloc[i])
                    bot = float(df["low"].iloc[i])
                    invalidated = False
                    status = "UNMITIGATED"
                    for k in range(i + 2, n):
                        if df["close"].iloc[k] > top:
                            invalidated = True
                            break
                        if df["high"].iloc[k] >= bot:
                            status = "TAPPED"
                    if not invalidated and bot > asian_high and bot >= eq500:
                        ob_all.append({
                            "Symbol": sym, "EvalDate": d_str, "TF": tf_str, "Dir": "BEARISH",
                            "BarTime": datetime.fromtimestamp(df["time"].iloc[i], tz=timezone.utc).strftime("%Y.%m.%d %H:%M"),
                            "Top": top, "Bottom": bot, "Status": status
                        })
                        
        # 2. iFVG Scan
        for i in range(2, n):
            if bias == "BULLISH" and df["high"].iloc[i] < df["low"].iloc[i-2]:
                top = float(df["low"].iloc[i-2])
                bot = float(df["high"].iloc[i])
                size = top - bot
                # Minimum size filter
                if size < min_size_price:
                    continue
                closed_through = -1
                for k in range(i + 1, n):
                    if df["close"].iloc[k] > top:
                        closed_through = k
                        break
                if closed_through != -1:
                    invalidated = False
                    status = "UNMITIGATED"
                    for k in range(closed_through + 1, n):
                        if df["close"].iloc[k] < bot:
                            invalidated = True
                            break
                        if df["low"].iloc[k] <= top:
                            status = "TAPPED"
                    if not invalidated and top < asian_low and top <= eq500:
                        ifvg_all.append({
                            "Symbol": sym, "EvalDate": d_str, "TF": tf_str, "Dir": "BULLISH",
                            "BarTime": datetime.fromtimestamp(df["time"].iloc[i], tz=timezone.utc).strftime("%Y.%m.%d %H:%M"),
                            "Top": top, "Bottom": bot, "Status": status
                        })
            elif bias == "BEARISH" and df["low"].iloc[i] > df["high"].iloc[i-2]:
                top = float(df["low"].iloc[i])
                bot = float(df["high"].iloc[i-2])
                size = top - bot
                if size < min_size_price:
                    continue
                closed_through = -1
                for k in range(i + 1, n):
                    if df["close"].iloc[k] < bot:
                        closed_through = k
                        break
                if closed_through != -1:
                    invalidated = False
                    status = "UNMITIGATED"
                    for k in range(closed_through + 1, n):
                        if df["close"].iloc[k] > top:
                            invalidated = True
                            break
                        if df["high"].iloc[k] >= bot:
                            status = "TAPPED"
                    if not invalidated and bot > asian_high and bot >= eq500:
                        ifvg_all.append({
                            "Symbol": sym, "EvalDate": d_str, "TF": tf_str, "Dir": "BEARISH",
                            "BarTime": datetime.fromtimestamp(df["time"].iloc[i], tz=timezone.utc).strftime("%Y.%m.%d %H:%M"),
                            "Top": top, "Bottom": bot, "Status": status
                        })
                        
        # 3. BPR Scan & Opposite FVG pairs evidence
        bull_fvgs = []
        bear_fvgs = []
        for i in range(2, n):
            if df["low"].iloc[i] > df["high"].iloc[i-2]:
                bull_fvgs.append((df["high"].iloc[i-2], df["low"].iloc[i], i))
            if df["high"].iloc[i] < df["low"].iloc[i-2]:
                bear_fvgs.append((df["high"].iloc[i], df["low"].iloc[i-2], i))
                
        for b_bot, b_top, b_i in bull_fvgs:
            for be_bot, be_top, be_i in bear_fvgs:
                bpr_opposite_fvg_pairs_total += 1
                # Overlap check
                ov_bot = max(b_bot, be_bot)
                ov_top = min(b_top, be_top)
                if ov_top > ov_bot:
                    bpr_overlapping_pairs_total += 1
                    # Check if overlap passes bias, asian, and prem/disc
                    if bias == "BULLISH" and ov_top < asian_low and ov_top <= eq500:
                        bpr_all.append({"Top": ov_top, "Bottom": ov_bot})
                    elif bias == "BEARISH" and ov_bot > asian_high and ov_bot >= eq500:
                        bpr_all.append({"Top": ov_top, "Bottom": ov_bot})

df_ob = pd.DataFrame(ob_all)
df_ifvg = pd.DataFrame(ifvg_all)

print(f"Total OB found: {len(df_ob)}")
print(f"OB Status breakdown:\n{df_ob['Status'].value_counts()}")
ob_unmit = df_ob[df_ob['Status'] == 'UNMITIGATED']
print(f"Qualifying Unmitigated OBs (before Kill Zone): {len(ob_unmit)}")

print(f"\nTotal iFVG found (with min size >= 3.0/4.0 pips): {len(df_ifvg)}")
print(f"iFVG Status breakdown:\n{df_ifvg['Status'].value_counts()}")
ifvg_unmit = df_ifvg[df_ifvg['Status'] == 'UNMITIGATED']
print(f"Qualifying Unmitigated iFVGs (before Kill Zone): {len(ifvg_unmit)}")

print(f"\nBPR Evidence across 30 cases:")
print(f"Total opposite FVG pairs checked: {bpr_opposite_fvg_pairs_total}")
print(f"Total overlapping opposite FVG pairs: {bpr_overlapping_pairs_total}")
print(f"Overlapping pairs qualifying (Bias + Beyond Asian + Prem/Disc): {len(bpr_all)}")
