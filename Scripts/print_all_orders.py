import pandas as pd

df = pd.read_csv(r"D:\Quant Modle\execution_log.csv")
orders = df[df['Stage'] == 'ORDER_PLACED'].copy()
fills = df[df['Stage'] == 'ORDER_FILLED'].copy()
closes = df[df['Stage'] == 'POSITION_CLOSED'].copy()
cancels = df[df['Stage'] == 'ORDER_CANCELLED'].copy()

print(f"Total Orders Placed: {len(orders)}")
print(f"Indices in Orders: {orders['Symbol'].str.contains('30|100|500|40|TEC|NAS|SPX|DOW|GER').sum()}")

# Map order details
rows = []
for idx, o in orders.iterrows():
    sym = o['Symbol']
    t_ord = o['OrderTicket']
    entry = o['EntryPrice']
    sl = o['StopLoss']
    lots = o['LotSize']
    patt = o['PatternType']
    date = o['Date']
    time = o['Timestamp']
    
    # Check if filled
    f = fills[(fills['Symbol'] == sym) & (fills['OrderTicket'] == t_ord)]
    c = cancels[(cancels['Symbol'] == sym) & (cancels['OrderTicket'] == t_ord)]
    
    status = "PENDING"
    result = "Unfilled"
    if not c.empty:
        status = "CANCELLED"
        result = c.iloc[0]['SkipReason'] if pd.notna(c.iloc[0]['SkipReason']) and c.iloc[0]['SkipReason'] != "" else "Cancelled (24:00 / Invalidation)"
    elif not f.empty:
        status = "FILLED"
        pos_id = f.iloc[0]['PosTicket']
        cl = closes[(closes['Symbol'] == sym) & (closes['PosTicket'] == pos_id)]
        if not cl.empty:
            note = cl.iloc[0]['Note']
            result = note
        else:
            result = "Position Open / BE"

    dir_str = "BUY" if entry > sl else "SELL"
    rows.append({
        'Date': date,
        'Time': time,
        'Symbol': sym,
        'Dir': dir_str,
        'Ticket': int(t_ord),
        'Entry': entry,
        'SL': sl,
        'Lots': lots,
        'Pattern': patt,
        'Status': status,
        'Result': result
    })

res_df = pd.DataFrame(rows)
print("\n" + "=" * 130)
print(f"{'DATE':<10} | {'SYMBOL':<7} | {'DIR':<4} | {'TICKET':<6} | {'ENTRY':<10} | {'SL':<10} | {'LOTS':<5} | {'STATUS':<9} | {'RESULT'}")
print("=" * 130)
for _, r in res_df.iterrows():
    print(f"{r['Date']:<10} | {r['Symbol']:<7} | {r['Dir']:<4} | {r['Ticket']:<6} | {r['Entry']:<10.5f} | {r['SL']:<10.5f} | {r['Lots']:<5.2f} | {r['Status']:<9} | {r['Result']}")
print("=" * 130)
