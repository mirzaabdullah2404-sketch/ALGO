import sys
sys.stdout.reconfigure(encoding="utf-8")
import pandas as pd
import numpy as np
import MetaTrader5 as mt5
from datetime import datetime, timezone, timedelta

# Import the manual functions
from Scripts.test_manual_swings import extract_swings_manual

mt5.initialize()
m41_df = pd.read_csv(r"D:\Quant Modle\m41_parity_python.csv")
py_expected_df = pd.read_csv(r"D:\Quant Modle\m4_qualifying_python_zones.csv")

print(f"Expected Python FVGs: {len(py_expected_df[py_expected_df['Type'] == 'FVG'])}")
print(f"Expected Python Breakers: {len(py_expected_df[py_expected_df['Type'] == 'BREAKER'])}")
