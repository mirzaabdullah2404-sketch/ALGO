import pandas as pd

mql_df = pd.read_csv('m4_parity_mql5.csv')

dates = [
    ('EURUSD', '2026.03.18 07:00'),
    ('EURUSD', '2026.09.16 07:00'),
    ('GBPUSD', '2026.01.14 07:00')
]

for sym, dt in dates:
    print(f"\n==========================================")
    print(f"Qualifying Zones for {sym} {dt}")
    print(f"==========================================")
    sub = mql_df[(mql_df['Symbol'] == sym) & (mql_df['EvalDate'] == dt)]
    print(f"Total qualifying zones: {len(sub)}")
    for t in ['ORDER_BLOCK', 'FVG', 'IFVG', 'BREAKER', 'BPR', 'NESTED_FVG']:
        sub_t = sub[sub['Type'] == t]
        print(f"  {t}: {len(sub_t)}")
    
    print("\nDetailed list:")
    for idx, r in sub.iterrows():
        pips = (r['Top'] - r['Bottom']) * (100 if 'JPY' in sym else 10000)
        print(f"  {r['Type']:12} | {r['Timeframe']:2} | {r['BarTime']} | Top={r['Top']:.5f} Bot={r['Bottom']:.5f} | Size={pips:5.1f} pips | Status={r['Status']}")
