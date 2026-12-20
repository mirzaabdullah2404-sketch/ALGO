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

# Test swing_length = 5
sw_df5 = smc.smc.swing_highs_lows(df, swing_length=5)
print("Swing length 5 total non-nan:", sw_df5["HighLow"].notna().sum())

# Test swing_length = 2
sw_df2 = smc.smc.swing_highs_lows(df, swing_length=2)
print("Swing length 2 total non-nan:", sw_df2["HighLow"].notna().sum())

# Let's inspect manual implementation of swing_highs_lows
def manual_swing_highs_lows(df, swing_length):
    n = len(df)
    k = swing_length
    win = k * 2
    
    # 1. Rolling max/min of shifted series
    # shifted = high.shift(-k)
    # rolled = shifted.rolling(win).max()
    # At index i: shifted[i] = high[i+k]
    # shifted.rolling(win).max() at index i is max of shifted[i - win + 1 : i + 1]
    # which is max of high[i - win + 1 + k : i + 1 + k] = max of high[i - k + 1 : i + k + 1]
    # That is a window of length 2*k: from i - k + 1 to i + k!
    highs = df["high"].values
    lows = df["low"].values
    
    shl = np.full(n, np.nan)
    for i in range(win - 1, n - k):
        # window in shifted was [i - win + 1 : i + 1]
        # corresponding indices in high are [i - k + 1 : i + k + 1]
        w_start = i - k + 1
        w_end = i + k + 1
        max_val = np.max(highs[w_start:w_end])
        min_val = np.min(lows[w_start:w_end])
        
        if highs[i] == max_val:
            shl[i] = 1.0
        elif lows[i] == min_val:
            shl[i] = -1.0
            
    # Now let's compare with sw_df initial before while loop
    return shl

# Let's verify
shl5_manual = manual_swing_highs_lows(df, 5)
print("Manual match check:")
s_sw5 = np.where(
    df["high"] == df["high"].shift(-5).rolling(10).max(),
    1.0,
    np.where(
        df["low"] == df["low"].shift(-5).rolling(10).min(),
        -1.0,
        np.nan
    )
)
print("Diff count:", np.nan_to_num(shl5_manual) != np.nan_to_num(s_sw5))
print("Total matching positions:", np.sum((np.isnan(shl5_manual) == np.isnan(s_sw5)) & (np.nan_to_num(shl5_manual) == np.nan_to_num(s_sw5))))
