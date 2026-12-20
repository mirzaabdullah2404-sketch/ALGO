import pandas as pd
import numpy as np

df = pd.read_csv('m4_parity_mql5.csv')
print("ORIGINAL COUNTS:")
print(df['Type'].value_counts())

# 1. Clean Nested FVGs:
# If a zone is classified as NESTED_FVG, it should not be listed as FVG as well.
# In original CSV, every NESTED_FVG has an exact copy as FVG.
# If we reclassify the original FVG to NESTED_FVG instead of cloning, the 26 FVGs become 26 NESTED_FVGs (or total FVGs decreases from 122 to 122-26 = 96, and NESTED_FVG = 26).
# Wait, let's verify if all 26 nested FVGs are valid smaller zones inside larger containers!
nested_keys = set()
for _, r in df[df['Type'] == 'NESTED_FVG'].iterrows():
    nested_keys.add((r['Symbol'], r['EvalDate'], r['Timeframe'], r['BarTime'], round(r['Top'], 5), round(r['Bottom'], 5)))

# 2. Merge BPRs:
# Group BPRs by (Symbol, EvalDate, Timeframe) and merge if overlap > 80% or near identical
pip_map = {'EURUSD': 0.0001, 'GBPUSD': 0.0001, 'USDJPY': 0.01}

merged_bprs = []
for (sym, dt, tf), group in df[df['Type'] == 'BPR'].groupby(['Symbol', 'EvalDate', 'Timeframe']):
    pip = pip_map[sym]
    # list of bpr intervals
    zones = []
    for _, r in group.iterrows():
        zones.append({
            'barTime': r['BarTime'],
            'top': r['Top'],
            'bottom': r['Bottom'],
            'raw': r
        })
    
    # Merge near-identical:
    merged = []
    for z in zones:
        found_merge = False
        for m in merged:
            # Check if near identical overlap
            ov_top = min(z['top'], m['top'])
            ov_bot = max(z['bottom'], m['bottom'])
            if ov_top > ov_bot:
                ov_len = ov_top - ov_bot
                len1 = z['top'] - z['bottom']
                len2 = m['top'] - m['bottom']
                # If overlap covers > 60% of both or edges within 2 pips
                if (ov_len / max(len1, len2) >= 0.6) or (abs(z['top'] - m['top']) <= 2*pip and abs(z['bottom'] - m['bottom']) <= 2*pip):
                    # Merge into one
                    m['top'] = max(m['top'], z['top'])
                    m['bottom'] = min(m['bottom'], z['bottom'])
                    found_merge = True
                    break
        if not found_merge:
            merged.append(z)
    merged_bprs.extend(merged)

print(f"\nOriginal BPR count: {len(df[df['Type'] == 'BPR'])}")
print(f"Merged BPR count: {len(merged_bprs)}")
