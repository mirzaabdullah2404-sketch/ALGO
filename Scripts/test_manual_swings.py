import sys
sys.stdout.reconfigure(encoding="utf-8")
import pandas as pd
import numpy as np
import smartmoneyconcepts as smc
import MetaTrader5 as mt5

if not mt5.initialize():
    print("MT5 Init failed")
    sys.exit(1)

rates = mt5.copy_rates_from_pos("EURUSD", mt5.TIMEFRAME_H2, 0, 200)
df = pd.DataFrame(rates)

def extract_swings_manual(df, swing_length):
    n = len(df)
    k = swing_length
    win = k * 2
    highs = df["high"].values
    lows = df["low"].values
    times = df["time"].values
    
    shl = np.full(n, np.nan)
    # rolling window of size win on shifted series:
    # shifted[j] has NaN for j >= n - k.
    # shifted.rolling(win).max() at i requires win non-nan elements in shifted up to i,
    # which means i - win + 1 >= 0 and i < n - k!
    # That is i from win - 1 up to n - k - 1 inclusive.
    for i in range(win - 1, n - k):
        w_start = i - k + 1
        w_end = i + k + 1
        max_val = np.max(highs[w_start:w_end])
        min_val = np.min(lows[w_start:w_end])
        if highs[i] == max_val:
            shl[i] = 1.0
        elif lows[i] == min_val:
            shl[i] = -1.0
            
    while True:
        pos = np.where(~np.isnan(shl))[0]
        if len(pos) < 2:
            break
        curr = shl[pos[:-1]]
        nxt = shl[pos[1:]]
        h_curr = highs[pos[:-1]]
        h_next = highs[pos[1:]]
        l_curr = lows[pos[:-1]]
        l_next = lows[pos[1:]]
        
        to_remove = np.zeros(len(pos), dtype=bool)
        consec_h = (curr == 1) & (nxt == 1)
        to_remove[:-1] |= consec_h & (h_curr < h_next)
        to_remove[1:] |= consec_h & (h_curr >= h_next)
        
        consec_l = (curr == -1) & (nxt == -1)
        to_remove[:-1] |= consec_l & (l_curr > l_next)
        to_remove[1:] |= consec_l & (l_curr <= l_next)
        
        if not to_remove.any():
            break
        shl[pos[to_remove]] = np.nan
        
    pos = np.where(~np.isnan(shl))[0]
    if len(pos) > 0:
        if shl[pos[0]] == 1:
            shl[0] = -1
        if shl[pos[0]] == -1:
            shl[0] = 1
        if shl[pos[-1]] == -1:
            shl[-1] = 1
        if shl[pos[-1]] == 1:
            shl[-1] = -1
            
    raw_swings = []
    for i in range(n):
        if not np.isnan(shl[i]):
            is_h = (shl[i] == 1.0)
            p = highs[i] if is_h else lows[i]
            raw_swings.append({
                "idx": i,
                "type": "HIGH" if is_h else "LOW",
                "price": p,
                "time": times[i]
            })
            
    cleaned = []
    for s in raw_swings:
        if not cleaned or s["type"] != cleaned[-1]["type"]:
            cleaned.append(s)
        else:
            last = cleaned[-1]
            if s["type"] == "HIGH" and s["price"] > last["price"]:
                cleaned[-1] = s
            elif s["type"] == "LOW" and s["price"] < last["price"]:
                cleaned[-1] = s
                
    return cleaned

sys.path.insert(0, r"C:\Users\Mirza Abdullah\.gemini\antigravity\scratch\quant_trading_system")
from Module_4_3_FVG import FVGMapper
mapper = FVGMapper(swing_length=5)
py_swings = mapper._extract_swings(df)
manual_swings = extract_swings_manual(df, 5)

print(f"py_swings count: {len(py_swings)}, manual_swings count: {len(manual_swings)}")
match = True
for i in range(max(len(py_swings), len(manual_swings))):
    p = py_swings[i] if i < len(py_swings) else None
    m = manual_swings[i] if i < len(manual_swings) else None
    if p != m:
        print(f"Mismatch at {i}: py={p}, manual={m}")
        match = False
if match:
    print("100% PERFECT MATCH FOR SWINGS!")
