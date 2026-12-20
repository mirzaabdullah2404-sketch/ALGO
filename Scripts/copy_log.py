import shutil
import glob
import os

candidates = glob.glob(os.path.expandvars(r"%APPDATA%\MetaQuotes\Tester\**\execution_log.csv"), recursive=True)
if not candidates:
    print("No candidates found")
    exit(1)

src = max(candidates, key=os.path.getmtime)
print("Source:", src)
print("Size:", os.path.getsize(src), "bytes")
dest1 = r"D:\Quant Modle\execution_log.csv"
dest2 = r"D:\Quant Modle\execution_log_after_bugfix.csv"
shutil.copyfile(src, dest1)
shutil.copyfile(src, dest2)
print("Copied successfully to", dest1, "and", dest2)
