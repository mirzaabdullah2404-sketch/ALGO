import pandas as pd
import re

# Read agent log to get exact MT5 deals
agent_log = r"C:\Users\Mirza Abdullah\AppData\Roaming\MetaQuotes\Tester\D0E8209F77C8CF37AD8BF550E51FF075\Agent-127.0.0.1-3000\logs\20261109.log"
with open(agent_log, "r", encoding="utf-16", errors="ignore") as f:
    lines = f.readlines()

deal_lines = [l.strip() for l in lines if "deal #" in l]
print("Total deal events recorded in agent log:", len(deal_lines))
for dl in deal_lines:
    print(dl)
