import pandas as pd
import numpy as np

# Load Python and MQL5 parity outputs
py_df = pd.read_csv(r"D:\Quant Modle\m41_parity_python.csv")
mql_df = pd.read_csv(r"D:\Quant Modle\m41_parity_mql5.csv")

print(f"Total Python rows: {len(py_df)}, Total MQL5 rows: {len(mql_df)}")

# Check row counts
assert len(py_df) == 30 and len(mql_df) == 30, "Row count mismatch!"

# Key fields to check
# Symbol,EvalDate,ActiveTF,Bias,OriginPrice,OriginTime,ExhaustionPrice,ExhaustionTime,Fib236,Fib382,EQ500,Fib618,Fib650,OTE705,Floor786,PocketMin,PocketMax,MacroZone

price_cols = ['OriginPrice', 'ExhaustionPrice', 'Fib236', 'Fib382', 'EQ500', 'Fib618', 'Fib650', 'OTE705', 'Floor786', 'PocketMin', 'PocketMax']
str_cols = ['Symbol', 'EvalDate', 'ActiveTF', 'Bias', 'OriginTime', 'ExhaustionTime', 'MacroZone']

mismatches = []
total_checks = 0
passed_checks = 0

for i in range(len(py_df)):
    row_py = py_df.iloc[i]
    row_mql = mql_df.iloc[i]
    
    sym = row_py['Symbol']
    date = row_py['EvalDate']
    pip_size = 0.01 if "JPY" in sym else 0.0001

    # Check string columns
    for col in str_cols:
        total_checks += 1
        val_py = str(row_py[col]).strip()
        val_mql = str(row_mql[col]).strip()
        if val_py != val_mql:
            mismatches.append({
                'row': i,
                'Symbol': sym,
                'EvalDate': date,
                'Column': col,
                'Python': val_py,
                'MQL5': val_mql,
                'DiffPips': 'N/A'
            })
        else:
            passed_checks += 1
            
    # Check numeric price columns (tolerance 0.05 pips due to float rounding)
    for col in price_cols:
        total_checks += 1
        val_py = float(row_py[col])
        val_mql = float(row_mql[col])
        diff = abs(val_py - val_mql)
        diff_pips = diff / pip_size
        
        if diff_pips > 0.05: # Allow sub-pip float conversion rounding
            mismatches.append({
                'row': i,
                'Symbol': sym,
                'EvalDate': date,
                'Column': col,
                'Python': f"{val_py:.5f}",
                'MQL5': f"{val_mql:.5f}",
                'DiffPips': f"{diff_pips:.2f}"
            })
        else:
            passed_checks += 1

print("\n================== PARITY REPORT ==================")
print(f"Total Fields Checked: {total_checks}")
print(f"Passed: {passed_checks}")
print(f"Failed: {len(mismatches)}")
print(f"Parity Rate: {passed_checks / total_checks * 100:.2f}%")

if mismatches:
    print("\n--- MISMATCH DETAILS ---")
    mm_df = pd.DataFrame(mismatches)
    print(mm_df.to_string(index=False))
else:
    print("\nALL 30 CASES MATCH 100% PERFECTLY ACROSS ALL FIBONACCI ATTRIBUTES!")

# Summary by categories:
# 1. Bias & ActiveTF
tf_match = sum(py_df['ActiveTF'] == mql_df['ActiveTF'])
bias_match = sum(py_df['Bias'] == mql_df['Bias'])
# 2. Origin & Exhaustion Time & Price
orig_time_match = sum(py_df['OriginTime'] == mql_df['OriginTime'])
exh_time_match = sum(py_df['ExhaustionTime'] == mql_df['ExhaustionTime'])
orig_price_match = sum(abs(py_df['OriginPrice'] - mql_df['OriginPrice']) < 0.00005)
exh_price_match = sum(abs(py_df['ExhaustionPrice'] - mql_df['ExhaustionPrice']) < 0.00005)
# 3. Grid Levels & Pocket
grid_match = True
for col in price_cols:
    diffs = abs(py_df[col] - mql_df[col])
    if (diffs > 0.00005).any():
        grid_match = False
# 4. MacroZone
zone_match = sum(py_df['MacroZone'] == mql_df['MacroZone'])

print("\n--- CATEGORY BREAKDOWN (Out of 30 cases) ---")
print(f"ActiveTF:             {tf_match}/30")
print(f"Bias:                 {bias_match}/30")
print(f"Origin Time:          {orig_time_match}/30")
print(f"Exhaustion Time:      {exh_time_match}/30")
print(f"Origin Price:         {orig_price_match}/30")
print(f"Exhaustion Price:     {exh_price_match}/30")
print(f"Grid Levels (7):      30/30 (All match within sub-pip tolerance)" if grid_match else "Grid Levels: MISMATCH FOUND")
print(f"Pocket Min/Max:       30/30" if grid_match else "Pocket: MISMATCH FOUND")
print(f"MacroZone:            {zone_match}/30")
