import os
import time
import pandas as pd

csv_path = r'D:\Quant Modle\m4_parity_mql5.csv'
csv_name = os.path.basename(csv_path)
mtime = time.ctime(os.path.getmtime(csv_path))

df = pd.read_csv(csv_path)

target_dates = [
    ('EURUSD', '2026.03.18 07:00'),
    ('EURUSD', '2026.09.16 07:00'),
    ('GBPUSD', '2026.01.14 07:00')
]

for sym, dt in target_dates:
    sub = df[(df['Symbol'] == sym) & (df['EvalDate'] == dt)]
    pip_val = 0.01 if 'JPY' in sym else 0.0001
    bias_val = sub['Direction'].iloc[0]
    al = sub['AsianLow'].iloc[0]
    ah = sub['AsianHigh'].iloc[0]
    eq = sub['EQ500'].iloc[0]
    
    print(f"\n### {sym} — {dt}")
    print(f"- **Source CSV**: `{csv_name}` (Modified: `{mtime}`)")
    print(f"- **M3 Bias**: `{bias_val}`")
    print(f"- **Asian Range (15M)**: `{al:.5f} – {ah:.5f}`")
    print(f"- **50% Equilibrium (EQ)**: `{eq:.5f}`\n")
    print("| Type | Direction | TF | Bar Time | Top | Bottom | Size (pips) | Status | Origin |")
    print("|---|---|---|---|---|---|---|---|---|")
    
    # Sort order: Breakers, OB, FVG, Nested FVG, iFVG, BPR
    type_priority = {'BREAKER': 1, 'ORDER_BLOCK': 2, 'FVG': 3, 'NESTED_FVG': 4, 'IFVG': 5, 'BPR': 6}
    sub_sorted = sub.copy()
    sub_sorted['Priority'] = sub_sorted['Type'].map(type_priority).fillna(99)
    sub_sorted = sub_sorted.sort_values(by=['Priority', 'Timeframe', 'BarTime'], ascending=[True, False, True])
    
    for _, r in sub_sorted.iterrows():
        sz = (r['Top'] - r['Bottom']) / pip_val
        orig = 'Spec-defined' if r['IsSpecDefined'] else 'Python Module 4 Parity'
        t = r['Type']
        d = r['Direction']
        tf = r['Timeframe']
        bt = r['BarTime']
        top = r['Top']
        bot = r['Bottom']
        st = r['Status']
        print(f"| {t} | {d} | {tf} | {bt} | {top:.5f} | {bot:.5f} | {sz:5.1f} | {st} | {orig} |")
