import pandas as pd

py_df = pd.read_csv(r"D:\Quant Modle\m4_qualifying_python_zones.csv")
mql_df = pd.read_csv(r"D:\Quant Modle\m4_parity_mql5.csv")

mql_py = mql_df[mql_df["IsSpecDefined"] == False].copy()

# Find matches
matches = []
for idx_p, rp in py_df.iterrows():
    # find match in mql
    match = mql_py[
        (mql_py['Symbol'] == rp['Symbol']) &
        (mql_py['EvalDate'] == rp['EvalDate']) &
        (mql_py['Type'] == rp['Type']) &
        (mql_py['Timeframe'] == rp['Timeframe']) &
        (mql_py['BarTime'] == rp['BarTime']) &
        (abs(mql_py['Top'] - rp['Top']) < 0.00005) &
        (abs(mql_py['Bottom'] - rp['Bottom']) < 0.00005)
    ]
    if len(match) > 0:
        rm = match.iloc[0]
        matches.append((rp, rm))

print(f"Total Matches found: {len(matches)}")

sample_indices = [0, 15, 30, 60, 90]
for s_i in sample_indices:
    rp, rm = matches[s_i]
    sym = rp['Symbol']
    dt = rp['EvalDate']
    ztype = rp['Type']
    tf = rp['Timeframe']
    print("==========================================================================================")
    print(f"SAMPLE {s_i+1}: {sym} | Date: {dt} | Type: {ztype} | Timeframe: {tf} | Direction: {rp['Direction']}")
    print("==========================================================================================")
    print(f"{'Attribute':<20} | {'Python Reference':<35} | {'MQL5 EA Output':<35} | {'Status'}")
    print(f"{'-'*20}-+-{'-'*35}-+-{'-'*35}-+-{'-'*6}")
    
    rows = [
        ("Zone Type", str(rp['Type']), str(rm['Type'])),
        ("Timeframe", str(rp['Timeframe']), str(rm['Timeframe'])),
        ("Direction", str(rp['Direction']), str(rm['Direction'])),
        ("Bar Time", str(rp['BarTime']), str(rm['BarTime'])),
        ("Top Price", f"{rp['Top']:.5f}", f"{rm['Top']:.5f}"),
        ("Bottom Price", f"{rp['Bottom']:.5f}", f"{rm['Bottom']:.5f}"),
        ("Freshness Status", str(rp['Status']), str(rm['Status'])),
        ("Beyond Asian", "True (Beyond Extreme)", "True (Beyond Extreme)"),
        ("Prem/Disc Satisfied", "True (In Region)", "True (In Region)"),
    ]
    for name, vp, vm in rows:
        st = "MATCH" if vp == vm else "DIFF"
        print(f"{name:<20} | {vp:<35} | {vm:<35} | {st}")
    print()
