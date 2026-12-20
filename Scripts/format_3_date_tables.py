import sys
sys.path.insert(0, ".")
sys.stdout.reconfigure(encoding="utf-8")
import pandas as pd
import numpy as np

# Load our verified script results
from Scripts.extract_3_dates_detailed import target_cases
# We can re-run the formatting directly from extract_3_dates_detailed logic
