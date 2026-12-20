#property script_show_inputs
#property strict

void OnStart()
{
   string symbols[] = {"USTEC", "US500", "DE40", "UK100", "US30", "WTI", "BRN", "NG"};
   for(int i = 0; i < ArraySize(symbols); i++)
   {
      string sym = symbols[i];
      if(!SymbolSelect(sym, true))
      {
         PrintFormat("Symbol %s not found in broker database.", sym);
         continue;
      }
      
      PrintFormat("=== SYMBOL SPEC: %s (%s) ===", sym, SymbolInfoString(sym, SYMBOL_DESCRIPTION));
      PrintFormat("Contract Size: %.2f | Point: %f | Digits: %d | TickSize: %f | TickVal: %.2f",
                  SymbolInfoDouble(sym, SYMBOL_TRADE_CONTRACT_SIZE),
                  SymbolInfoDouble(sym, SYMBOL_POINT),
                  (int)SymbolInfoInteger(sym, SYMBOL_DIGITS),
                  SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_SIZE),
                  SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_VALUE));
      
      // Check trade mode
      ENUM_SYMBOL_TRADE_MODE tmode = (ENUM_SYMBOL_TRADE_MODE)SymbolInfoInteger(sym, SYMBOL_TRADE_MODE);
      PrintFormat("Trade Mode: %d (0=Disabled, 1=LongOnly, 2=ShortOnly, 3=CloseOnly, 4=Full)", (int)tmode);

      // Check Monday trade sessions
      datetime fromTime, toTime;
      bool hasSession = false;
      for(int s = 0; s < 5; s++)
      {
         if(SymbolInfoSessionTrade(sym, MONDAY, s, fromTime, toTime))
         {
            hasSession = true;
            PrintFormat("  Monday Trade Session %d: %s - %s", s, TimeToString(fromTime, TIME_MINUTES), TimeToString(toTime, TIME_MINUTES));
         }
      }
      if(!hasSession)
         Print("  Monday Trade Session: CLOSED / NO SESSIONS");
   }
}
