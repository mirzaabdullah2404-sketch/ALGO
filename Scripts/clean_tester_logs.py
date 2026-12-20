import os
import glob

files = glob.glob(os.path.expandvars(r"%APPDATA%\MetaQuotes\Tester\**\execution_log.csv"), recursive=True)
for f in files:
    try:
        os.remove(f)
        print("Removed:", f)
    except Exception as e:
        print("Failed to remove:", f, e)

local_f = r"D:\Quant Modle\execution_log.csv"
if os.path.exists(local_f):
    try:
        os.remove(local_f)
        print("Removed local execution_log.csv")
    except Exception as e:
        print("Failed to remove local:", e)
