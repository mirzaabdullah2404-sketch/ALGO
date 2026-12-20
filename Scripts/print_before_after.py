import pandas as pd
import time
import os

def generate_funnel(csv_path, label):
    df = pd.read_csv(csv_path)
    symbols = ["EURUSD", "GBPUSD", "USDJPY", "AUDUSD", "XAUUSD"]
    mtime_str = time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(os.path.getmtime(csv_path)))
    
    print(f"\n### {label}")
    print(f"- **Source CSV**: `{os.path.basename(csv_path)}` ({os.path.getsize(csv_path):,} bytes, modified {mtime_str})")
    print("\n| Symbol | Days | Asian Ranges | Snapshots | Bias Set | Taps | MSS Found | Patterns | Orders | Fills | Cancels | TP1 (1:2) | Breakeven | TP2 (1:3) | Stop-Outs |")
    print("| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |")
    
    for sym in symbols:
        sub = df[df['Symbol'] == sym]
        if sub.empty:
            print(f"| {sym} | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |")
            continue
        days = sub['Date'].nunique()
        asian = len(sub[sub['Stage'] == 'ASIAN_RANGE'])
        snaps = len(sub[sub['Stage'] == 'BIAS_SNAPSHOT'])
        bias_set = len(sub[(sub['Stage'] == 'BIAS_SNAPSHOT') & (sub['Bias'].isin(['BULLISH', 'BEARISH']))])
        taps = len(sub[sub['Stage'] == 'ZONE_TAP'])
        mss = len(sub[sub['Stage'] == 'MSS_CONFIRMED'])
        patterns = len(sub[sub['Stage'].isin(['PATTERN_SELECTED', 'PATTERN_CHOSEN'])])
        orders = len(sub[sub['Stage'] == 'ORDER_PLACED'])
        fills = len(sub[sub['Stage'] == 'ORDER_FILLED'])
        cancels = len(sub[sub['Stage'] == 'ORDER_CANCELLED'])
        tp1 = len(sub[(sub['Stage'] == 'MODIFICATION_BE') | ((sub['Stage'] == 'POSITION_CLOSED') & (sub['Note'].str.contains('1:2', na=False)))])
        be = len(sub[sub['Stage'] == 'MODIFICATION_BE'])
        tp2 = len(sub[(sub['Stage'] == 'POSITION_CLOSED') & (sub['Note'].str.contains('1:3', na=False))])
        sl = len(sub[(sub['Stage'] == 'POSITION_CLOSED') & (sub['Note'].str.contains('SL|Stop', case=False, na=False))])
        print(f"| {sym} | {days} | {asian} | {snaps} | {bias_set} | {taps} | {mss} | {patterns} | {orders} | {fills} | {cancels} | {tp1} | {be} | {tp2} | {sl} |")

generate_funnel(r"D:\Quant Modle\execution_log_3months.csv", "BEFORE BUG FIX (Strict Equality Check Omitting STRONG_BULLISH/BEARISH)")
generate_funnel(r"D:\Quant Modle\execution_log_after_bugfix.csv", "AFTER BUG FIX (Treating STRONG_BULLISH as Bullish & STRONG_BEARISH as Bearish)")
