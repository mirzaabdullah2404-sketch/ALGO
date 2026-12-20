import pandas as pd

py = pd.read_csv(r"D:\Quant Modle\m41_parity_python.csv")
mql = pd.read_csv(r"D:\Quant Modle\m41_parity_mql5.csv")

sample_indices = [0, 2, 10, 14, 23]
for idx in sample_indices:
    r_py = py.iloc[idx]
    r_mql = mql.iloc[idx]
    sym = r_py["Symbol"]
    dt = r_py["EvalDate"]
    tf = r_py["ActiveTF"]
    bias = r_py["Bias"]
    print(f"==========================================================================================")
    print(f"CASE {idx+1}: {sym} | Date: {dt} | Active TF: {tf} | Direction: {bias}")
    print(f"==========================================================================================")
    print(f"{'Metric / Level':<20} | {'Python Reference':<35} | {'MQL5 EA Output':<35} | {'Status'}")
    print(f"{'-'*20}-+-{'-'*35}-+-{'-'*35}-+-{'-'*6}")
    
    fields = [
        ("Origin (1.0)", f"{r_py['OriginPrice']:.5f} ({r_py['OriginTime']})", f"{r_mql['OriginPrice']:.5f} ({r_mql['OriginTime']})"),
        ("Exhaustion (0.0)", f"{r_py['ExhaustionPrice']:.5f} ({r_py['ExhaustionTime']})", f"{r_mql['ExhaustionPrice']:.5f} ({r_mql['ExhaustionTime']})"),
        ("Fib 23.6%", f"{r_py['Fib236']:.5f}", f"{r_mql['Fib236']:.5f}"),
        ("Fib 38.2%", f"{r_py['Fib382']:.5f}", f"{r_mql['Fib382']:.5f}"),
        ("EQ 50.0%", f"{r_py['EQ500']:.5f}", f"{r_mql['EQ500']:.5f}"),
        ("Fib 61.8%", f"{r_py['Fib618']:.5f}", f"{r_mql['Fib618']:.5f}"),
        ("Fib 65.0%", f"{r_py['Fib650']:.5f}", f"{r_mql['Fib650']:.5f}"),
        ("OTE 70.5%", f"{r_py['OTE705']:.5f}", f"{r_mql['OTE705']:.5f}"),
        ("Deep 78.6%", f"{r_py['Floor786']:.5f}", f"{r_mql['Floor786']:.5f}"),
        ("Pocket Bounds", f"[{r_py['PocketMin']:.5f}, {r_py['PocketMax']:.5f}]", f"[{r_mql['PocketMin']:.5f}, {r_mql['PocketMax']:.5f}]"),
        ("Classification", f"{r_py['MacroZone']}", f"{r_mql['MacroZone']}")
    ]
    for name, v_py, v_mql in fields:
        match = "MATCH" if v_py == v_mql else "DIFF"
        print(f"{name:<20} | {v_py:<35} | {v_mql:<35} | {match}")
    print()
