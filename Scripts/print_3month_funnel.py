import os
import sys
import time
import pandas as pd
import glob

def print_funnel():
    # Find execution_log.csv across tester directory and local
    candidates = glob.glob(os.path.expandvars(r"%APPDATA%\MetaQuotes\Tester\**\execution_log.csv"), recursive=True)
    candidates += glob.glob(r"D:\Quant Modle\**\execution_log.csv", recursive=True)
    
    if not candidates:
        print("[ERROR] No execution_log.csv found!")
        return

    # Pick the most recently modified execution_log.csv
    csv_path = max(candidates, key=os.path.getmtime)
    mtime_str = time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(os.path.getmtime(csv_path)))
    
    print(f"=== EXECUTION LOG AUDIT REPORT ===")
    print(f"Source File : {csv_path}")
    print(f"File Size   : {os.path.getsize(csv_path):,} bytes")
    print(f"Last Modified: {mtime_str}\n")

    try:
        df = pd.read_csv(csv_path)
    except Exception as e:
        print(f"[ERROR] Failed to read CSV: {e}")
        return

    if df.empty:
        print("[WARNING] execution_log.csv is empty.")
        return

    symbols = ["EURUSD", "GBPUSD", "USDJPY", "AUDUSD", "XAUUSD"]
    
    print("=" * 120)
    print(f"{'SYMBOL':<8} | {'DAYS':<4} | {'ASIAN':<5} | {'SNAP':<4} | {'BIAS':<4} | {'TAPS':<4} | {'MSS':<4} | {'PATT':<4} | {'ORDR':<4} | {'FILL':<4} | {'CANC':<4} | {'TP1(1:2)':<8} | {'BE':<4} | {'TP2(1:3)':<8} | {'SL':<4}")
    print("=" * 120)

    for sym in symbols:
        sub = df[df['Symbol'] == sym]
        if sub.empty:
            print(f"{sym:<8} | {0:<4} | {0:<5} | {0:<4} | {0:<4} | {0:<4} | {0:<4} | {0:<4} | {0:<4} | {0:<4} | {0:<4} | {0:<8} | {0:<4} | {0:<8} | {0:<4}")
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

        print(f"{sym:<8} | {days:<4} | {asian:<5} | {snaps:<4} | {bias_set:<4} | {taps:<4} | {mss:<4} | {patterns:<4} | {orders:<4} | {fills:<4} | {cancels:<4} | {tp1:<8} | {be:<4} | {tp2:<8} | {sl:<4}")

    print("=" * 120)
    print("\n--- DETAILED SKIP REASONS BREAKDOWN PER SYMBOL ---")
    skips = df[df['Stage'] == 'TRADE_SKIPPED']
    if skips.empty:
        print("No trades were recorded as skipped in the log.")
    else:
        for sym in symbols:
            sym_skips = skips[skips['Symbol'] == sym]
            print(f"\n[{sym}] Total Skips: {len(sym_skips)}")
            if sym_skips.empty:
                print("  None")
            else:
                counts = sym_skips['SkipReason'].value_counts()
                for reason, count in counts.items():
                    print(f"  - {reason:<45} : {count} times")

if __name__ == '__main__':
    print_funnel()
