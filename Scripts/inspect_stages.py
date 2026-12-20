import pandas as pd
df = pd.read_csv(r"D:\Quant Modle\execution_log.csv")
print("Unique stages:")
print(df["Stage"].value_counts())
print("\nNon-skip rows:")
non_skip = df[~df["Stage"].isin(["ASIAN_RANGE", "TRADE_SKIPPED"])]
print(non_skip[["Date", "Symbol", "Stage", "Bias", "PatternType", "OrderTicket", "Note"]])
