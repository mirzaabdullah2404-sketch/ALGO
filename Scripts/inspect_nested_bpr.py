import pandas as pd

df = pd.read_csv('m4_parity_mql5.csv')
nested = df[df['Type'] == 'NESTED_FVG']
containers = df[(df['Type'] == 'FVG') | (df['Type'] == 'ORDER_BLOCK')]

print("=== NESTED FVG CONTAINERS ===")
for idx, r in nested.iterrows():
    sub = containers[(containers['Symbol'] == r['Symbol']) & (containers['EvalDate'] == r['EvalDate'])]
    matching = []
    for _, c in sub.iterrows():
        is_same = (c['Type'] == 'FVG' and c['Timeframe'] == r['Timeframe'] and c['BarTime'] == r['BarTime'] and c['Top'] == r['Top'] and c['Bottom'] == r['Bottom'])
        if not is_same:
            if r['Top'] <= c['Top'] and r['Bottom'] >= c['Bottom'] and (c['Top'] - c['Bottom']) > (r['Top'] - r['Bottom']):
                matching.append(f"{c['Type']} {c['Timeframe']} {c['BarTime']} [{c['Bottom']:.5f}-{c['Top']:.5f}]")
    print(f"{r['Symbol']} {r['EvalDate']} Nested: {r['Timeframe']} {r['BarTime']} [{r['Bottom']:.5f}-{r['Top']:.5f}] inside: {matching}")

print("\n=== BPR DUPLICATE OVERLAPS ===")
bprs = df[df['Type'] == 'BPR']
for (sym, dt, tf), group in bprs.groupby(['Symbol', 'EvalDate', 'Timeframe']):
    if len(group) > 1:
        print(f"\n--- {sym} {dt} {tf} ({len(group)} BPRs) ---")
        for _, r in group.iterrows():
            print(f"  Bar: {r['BarTime']}, Range: [{r['Bottom']:.5f} - {r['Top']:.5f}], Height: {(r['Top']-r['Bottom']):.5f}")
