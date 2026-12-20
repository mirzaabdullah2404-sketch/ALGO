import shutil
import os

src = r"D:\Quant Modle\LiquiditySweepEA.ex5"
dst = os.path.expandvars(r"%APPDATA%\MetaQuotes\Terminal\D0E8209F77C8CF37AD8BF550E51FF075\MQL5\Experts\LiquiditySweepEA.ex5")
shutil.copyfile(src, dst)
print("Copied fresh EX5 to Experts directory! Size:", os.path.getsize(dst))
