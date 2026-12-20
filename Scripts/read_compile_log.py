import time
import os

p = r"D:\Quant Modle\compile_ea_final.log"
print("Log mtime:", time.ctime(os.path.getmtime(p)))
with open(p, "r", encoding="utf-16") as f:
    print(f.read()[-350:])
ex5 = r"D:\Quant Modle\LiquiditySweepEA.ex5"
if os.path.exists(ex5):
    print("EX5 mtime:", time.ctime(os.path.getmtime(ex5)), "Size:", os.path.getsize(ex5))
else:
    print("EX5 DOES NOT EXIST!")
