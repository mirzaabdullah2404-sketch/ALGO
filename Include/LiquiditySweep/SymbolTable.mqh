//+------------------------------------------------------------------+
//|                                                  SymbolTable.mqh |
//|          Session-Based Multi-Asset Liquidity Sweep Strategy v2.1 |
//|                                  Copyright 2026, Quant Developer |
//+------------------------------------------------------------------+
#property copyright "Quant Developer"
#property link      ""
#property strict

#include "Defines.mqh"

//+------------------------------------------------------------------+
//| Per-Symbol Specification Manager                                 |
//+------------------------------------------------------------------+
class CSymbolTable
{
private:
   SymbolConfig   m_configs[];
   int            m_totalSymbols;
   string         m_missingSymbols[];
   string         m_suggestedAliases[];
   int            m_missingCount;

   //--- Helper to clean string
   string CleanSymbolName(string rawSymbol)
   {
      string clean = rawSymbol;
      StringToUpper(clean);
      StringTrimLeft(clean);
      StringTrimRight(clean);
      return clean;
   }

   //--- Helper to resolve user alias from InpSymbolAliases
   string ResolveUserAlias(string rawSym, string aliasListCsv)
   {
      string cleanSym = CleanSymbolName(rawSym);
      if(aliasListCsv == "")
         return "";

      string pairs[];
      int count = StringSplit(aliasListCsv, ',', pairs);
      for(int i = 0; i < count; i++)
      {
         string p = pairs[i];
         StringTrimLeft(p);
         StringTrimRight(p);
         int eqIdx = StringFind(p, "=");
         if(eqIdx > 0)
         {
            string k = CleanSymbolName(StringSubstr(p, 0, eqIdx));
            string v = CleanSymbolName(StringSubstr(p, eqIdx + 1));
            if(k == cleanSym)
               return v;
         }
      }
      return "";
   }

   //--- Verify contract specs and safety for an aliased symbol
   bool VerifyAndValidateSymbol(string requestedSym, string targetSym, SymbolConfig &cfg)
   {
      if(!SymbolSelect(targetSym, true) && SymbolInfoInteger(targetSym, SYMBOL_SELECT) <= 0)
      {
         PrintFormat("[M1 ALIAS REJECTED] Target symbol '%s' for '%s' not accessible in broker feed.", targetSym, requestedSym);
         return false;
      }

      string symPath = "";
      SymbolInfoString(targetSym, SYMBOL_PATH, symPath);
      string symDesc = "";
      SymbolInfoString(targetSym, SYMBOL_DESCRIPTION, symDesc);
      double contractSize = SymbolInfoDouble(targetSym, SYMBOL_TRADE_CONTRACT_SIZE);
      double tickSize     = SymbolInfoDouble(targetSym, SYMBOL_TRADE_TICK_SIZE);
      double tickVal      = SymbolInfoDouble(targetSym, SYMBOL_TRADE_TICK_VALUE);
      long tradeMode      = SymbolInfoInteger(targetSym, SYMBOL_TRADE_MODE);

      // Commodity safety check: prevent mapping stock equities to commodity CFDs
      string reqUpper = CleanSymbolName(requestedSym);
      if(reqUpper == "USOIL" || reqUpper == "UKOIL" || reqUpper == "XNGUSD" || reqUpper == "CRUDE" || reqUpper == "NATGAS")
      {
         string pathUpper = symPath;
         StringToUpper(pathUpper);
         if(StringFind(pathUpper, "STOCK") >= 0 || StringFind(pathUpper, "EQUITY") >= 0 || StringFind(pathUpper, "SHARES") >= 0 ||
            StringFind(symDesc, "Inc") >= 0 || StringFind(symDesc, "Corp") >= 0 || StringFind(symDesc, "Co.") >= 0)
         {
            PrintFormat("******************************************************************");
            PrintFormat("[M1 COMMODITY ALERT] Requested '%s' maps to '%s' ('%s').", requestedSym, targetSym, symDesc);
            PrintFormat(" Path is '%s'. WTI, BRN and NG on this demo server are US STOCKS (W&T Offshore, Barnwell Industries, Novagold Resources), NOT oil or gas!", symPath);
            PrintFormat(" Marking '%s' UNAVAILABLE to prevent trading equity shares as commodities.", requestedSym);
            PrintFormat("******************************************************************");
            return false;
         }
      }

      if(!BuildSymbolConfig(targetSym, cfg))
      {
         PrintFormat("[M1 ERROR] Failed to build configuration for '%s'.", targetSym);
         return false;
      }

      string tmStr = "Full";
      if(tradeMode == 0) tmStr = "Disabled (Read-Only/Demo)";
      else if(tradeMode == 1) tmStr = "LongOnly";
      else if(tradeMode == 2) tmStr = "ShortOnly";
      else if(tradeMode == 3) tmStr = "CloseOnly";

      PrintFormat("[M1 ALIAS VERIFIED] %s -> %s | Desc: '%s' | Contract: %.1f | Point: %f | TickSz: %f | TickVal: %.2f | TradeMode: %s",
                  requestedSym, targetSym, symDesc, contractSize, cfg.pointSize, tickSize, tickVal, tmStr);
      return true;
   }

public:
   CSymbolTable() : m_totalSymbols(0), m_missingCount(0) {}
   ~CSymbolTable()
   {
      ArrayFree(m_configs);
      ArrayFree(m_missingSymbols);
      ArrayFree(m_suggestedAliases);
   }

   //--- Initialize table from comma-separated symbol string and verify Market Watch presence
   bool Initialize(string symbolListCsv, string aliasListCsv = "")
   {
      ArrayFree(m_configs);
      ArrayFree(m_missingSymbols);
      ArrayFree(m_suggestedAliases);
      m_totalSymbols = 0;
      m_missingCount = 0;

      string symbols[];
      int count = StringSplit(symbolListCsv, ',', symbols);
      if(count <= 0)
         return false;

      ArrayResize(m_configs, count);
      ArrayResize(m_missingSymbols, count);
      ArrayResize(m_suggestedAliases, count);
      int validCount = 0;

      Print("==================================================================");
      Print("       M1 UNIVERSE SPECIFICATION & MARKET WATCH VERIFICATION       ");
      Print("==================================================================");

      for(int i = 0; i < count; i++)
      {
         string sym = symbols[i];
         StringTrimLeft(sym);
         StringTrimRight(sym);
         if(sym == "")
            continue;

         // Check if symbol exists directly in Market Watch
         string activeSym = sym;
         bool inMarketWatch = false;
         if(SymbolInfoInteger(sym, SYMBOL_SELECT) > 0 || SymbolSelect(sym, true))
         {
            inMarketWatch = true;
         }
         else
         {
            // Try resolving via user alias list input first
            string userAlias = ResolveUserAlias(sym, aliasListCsv);
            if(userAlias != "" && (SymbolInfoInteger(userAlias, SYMBOL_SELECT) > 0 || SymbolSelect(userAlias, true)))
            {
               activeSym = userAlias;
               inMarketWatch = true;
               PrintFormat("[M1 USER ALIAS] '%s' mapped to broker symbol '%s'", sym, activeSym);
            }
            else
            {
               // Auto-detect broker alias
               string autoAlias = FindBrokerAlias(sym);
               if(autoAlias != "" && (SymbolInfoInteger(autoAlias, SYMBOL_SELECT) > 0 || SymbolSelect(autoAlias, true)))
               {
                  activeSym = autoAlias;
                  inMarketWatch = true;
                  PrintFormat("[M1 AUTO ALIAS] '%s' mapped to broker symbol '%s'", sym, activeSym);
               }
            }
         }

         if(!inMarketWatch)
         {
            string alias = FindBrokerAlias(sym);
            m_missingSymbols[m_missingCount]    = sym;
            m_suggestedAliases[m_missingCount]  = alias;
            m_missingCount++;

            PrintFormat("[M1 NO MATCH] Symbol '%s' from configuration table has NO match in Market Watch! %s",
                        sym, (alias != "" ? StringFormat("(Did you mean '%s'?)", alias) : "(No broker alias found)"));
            continue;
         }

         SymbolConfig cfg;
         if(VerifyAndValidateSymbol(sym, activeSym, cfg))
         {
            m_configs[validCount] = cfg;
            validCount++;
            string tmStr = "Full";
            if(cfg.tradeMode == 0) tmStr = "DISABLED (Demo/Analysis Only)";
            else if(cfg.tradeMode == 1) tmStr = "LongOnly";
            else if(cfg.tradeMode == 2) tmStr = "ShortOnly";
            else if(cfg.tradeMode == 3) tmStr = "CloseOnly";

            PrintFormat("[M1 MATCHED]  %-9s | Pip: %.5f | StopBuf: %4.0f pts | AsianRange: %4.0f - %4.0f pts | MaxSpread: %4.0f pts | TradeMode: %s%s",
                        cfg.symbol, cfg.pipSize, cfg.stopBufferPoints,
                        cfg.minAsianRangePoints, cfg.maxAsianRangePoints, cfg.maxSpreadPoints,
                        tmStr, (cfg.isIndex && cfg.isTradeDisabled ? " [Note: Indices show trading disabled on this demo server]" : ""));
         }
         else
         {
            m_missingSymbols[m_missingCount]   = sym;
            m_suggestedAliases[m_missingCount] = "(Unavailable: Failed Verification)";
            m_missingCount++;
         }
      }

      m_totalSymbols = validCount;
      ArrayResize(m_configs, m_totalSymbols);

      PrintFormat("------------------------------------------------------------------");
      PrintFormat("Market Watch Summary: %d matched & active, %d missing / unavailable.",
                  m_totalSymbols, m_missingCount);
      Print("==================================================================");

      return (m_totalSymbols > 0);
   }

   int TotalSymbols() const  { return m_totalSymbols; }
   int MissingCount() const  { return m_missingCount; }

   bool GetMissingEntry(int index, string &missingSym, string &suggestedAlias) const
   {
      if(index < 0 || index >= m_missingCount)
         return false;
      missingSym     = m_missingSymbols[index];
      suggestedAlias = m_suggestedAliases[index];
      return true;
   }

   bool GetConfigByIndex(int index, SymbolConfig &cfg) const
   {
      if(index < 0 || index >= m_totalSymbols)
         return false;
      cfg = m_configs[index];
      return true;
   }

   bool GetConfig(string symbol, SymbolConfig &cfg) const
   {
      for(int i = 0; i < m_totalSymbols; i++)
      {
         if(m_configs[i].symbol == symbol)
         {
            cfg = m_configs[i];
            return true;
         }
      }
      return false;
   }

private:
   //--- Search available broker symbols for a recognized alias
   string FindBrokerAlias(string raw)
   {
      string upper = CleanSymbolName(raw);
      string targetAliases[];

      if(upper == "NAS100" || upper == "NDX" || upper == "NQ")
      {
         ArrayResize(targetAliases, 4);
         targetAliases[0] = "USTEC"; targetAliases[1] = "NAS100"; targetAliases[2] = "USTECH"; targetAliases[3] = "NQ";
      }
      else if(upper == "SPX500" || upper == "SPX" || upper == "ES")
      {
         ArrayResize(targetAliases, 4);
         targetAliases[0] = "US500"; targetAliases[1] = "SPX500"; targetAliases[2] = "SP500"; targetAliases[3] = "ES";
      }
      else if(upper == "US30" || upper == "DJ30" || upper == "WS30")
      {
         ArrayResize(targetAliases, 4);
         targetAliases[0] = "US30"; targetAliases[1] = "DJ30"; targetAliases[2] = "WS30"; targetAliases[3] = "WALLSTREET";
      }
      else if(upper == "GER40" || upper == "DAX" || upper == "DE30" || upper == "DE40")
      {
         ArrayResize(targetAliases, 4);
         targetAliases[0] = "DE40"; targetAliases[1] = "GER40"; targetAliases[2] = "DAX"; targetAliases[3] = "GER30";
      }
      else if(upper == "USOIL" || upper == "WTI" || upper == "CRUDE")
      {
         ArrayResize(targetAliases, 4);
         targetAliases[0] = "WTI"; targetAliases[1] = "USOIL"; targetAliases[2] = "OIL"; targetAliases[3] = "CRUDE";
      }
      else if(upper == "UKOIL" || upper == "BRENT")
      {
         ArrayResize(targetAliases, 3);
         targetAliases[0] = "BRN"; targetAliases[1] = "BRENT"; targetAliases[2] = "UKOIL";
      }
      else if(upper == "XNGUSD" || upper == "NATGAS" || upper == "NG")
      {
         ArrayResize(targetAliases, 3);
         targetAliases[0] = "NG"; targetAliases[1] = "NATGAS"; targetAliases[2] = "XNGUSD";
      }
      else
      {
         return "";
      }

      int totalBrokerSymbols = SymbolsTotal(false);
      for(int a = 0; a < ArraySize(targetAliases); a++)
      {
         string target = targetAliases[a];
         for(int s = 0; s < totalBrokerSymbols; s++)
         {
            string brokerSym = SymbolName(s, false);
            string brokerClean = CleanSymbolName(brokerSym);
            if(brokerClean == target || StringFind(brokerClean, target) >= 0)
            {
               return brokerSym;
            }
         }
      }

      return "";
   }

   //--- Build specification for a given symbol
   bool BuildSymbolConfig(string sym, SymbolConfig &cfg)
   {
      cfg.symbol     = sym;
      cfg.pointSize  = SymbolInfoDouble(sym, SYMBOL_POINT);
      cfg.digits     = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);

      if(cfg.pointSize <= 0.0)
         cfg.pointSize = (_Point > 0.0 ? _Point : 0.00001);

      cfg.tradeMode       = SymbolInfoInteger(sym, SYMBOL_TRADE_MODE);
      cfg.isTradeDisabled = (cfg.tradeMode == 0);

      string upper = CleanSymbolName(sym);

      // Mandatory Safety: Trading on all Indices is disabled on this server
      if(StringFind(upper, "30") >= 0 || StringFind(upper, "100") >= 0 || StringFind(upper, "500") >= 0 ||
         StringFind(upper, "40") >= 0 || StringFind(upper, "DOW") >= 0 || StringFind(upper, "NAS") >= 0 ||
         StringFind(upper, "SPX") >= 0 || StringFind(upper, "TEC") >= 0 || StringFind(upper, "DAX") >= 0)
      {
         cfg.isTradeDisabled = true;
      }

      cfg.isForex  = false;
      cfg.isMetal  = false;
      cfg.isEnergy = false;
      cfg.isIndex  = false;
      cfg.equityGroup = "";

      // 1. Metals
      if(StringFind(upper, "XAU") >= 0 || StringFind(upper, "GOLD") >= 0)
      {
         cfg.isMetal       = true;
         cfg.baseCurrency  = "XAU";
         cfg.quoteCurrency = "USD";
         cfg.pipSize       = (cfg.digits == 3 ? 0.10 : 1.00);
         cfg.minFVGPoints         = 1.00 / cfg.pointSize;
         cfg.stopBufferPoints     = 2.50 / cfg.pointSize;
         cfg.minStopPoints        = 3.00 / cfg.pointSize;
         cfg.maxStopPoints        = 25.00 / cfg.pointSize;
         cfg.minAsianRangePoints  = 5.00 / cfg.pointSize;
         cfg.maxAsianRangePoints  = 45.00 / cfg.pointSize;
         cfg.maxSpreadPoints      = 0.40 / cfg.pointSize;
         return true;
      }
      if(StringFind(upper, "XAG") >= 0 || StringFind(upper, "SILVER") >= 0)
      {
         cfg.isMetal       = true;
         cfg.baseCurrency  = "XAG";
         cfg.quoteCurrency = "USD";
         cfg.pipSize       = 0.01;
         cfg.minFVGPoints         = 0.03 / cfg.pointSize;
         cfg.stopBufferPoints     = 0.08 / cfg.pointSize;
         cfg.minStopPoints        = 0.10 / cfg.pointSize;
         cfg.maxStopPoints        = 0.80 / cfg.pointSize;
         cfg.minAsianRangePoints  = 0.15 / cfg.pointSize;
         cfg.maxAsianRangePoints  = 1.50 / cfg.pointSize;
         cfg.maxSpreadPoints      = 0.03 / cfg.pointSize;
         return true;
      }

      // 2. Indices (Mandatory Safety: Trade Disabled on this broker server)
      if(StringFind(upper, "US30") >= 0 || StringFind(upper, "DJ30") >= 0 || StringFind(upper, "WS30") >= 0 || StringFind(upper, "DOW") >= 0)
      {
         cfg.isIndex         = true;
         cfg.isTradeDisabled = true;
         cfg.baseCurrency  = "USD";
         cfg.quoteCurrency = "USD";
         cfg.equityGroup   = "USD-EQUITY";
         cfg.pipSize       = 1.0;
         cfg.minFVGPoints         = 25.0 / cfg.pointSize;
         cfg.stopBufferPoints     = 40.0 / cfg.pointSize;
         cfg.minStopPoints        = 50.0 / cfg.pointSize;
         cfg.maxStopPoints        = 350.0 / cfg.pointSize;
         cfg.minAsianRangePoints  = 60.0 / cfg.pointSize;
         cfg.maxAsianRangePoints  = 400.0 / cfg.pointSize;
         cfg.maxSpreadPoints      = 8.0 / cfg.pointSize;
         return true;
      }
      if(StringFind(upper, "NAS100") >= 0 || StringFind(upper, "USTEC") >= 0 || StringFind(upper, "NDX") >= 0 || StringFind(upper, "NQ") >= 0)
      {
         cfg.isIndex       = true;
         cfg.baseCurrency  = "USD";
         cfg.quoteCurrency = "USD";
         cfg.equityGroup   = "USD-EQUITY";
         cfg.pipSize       = 1.0;
         cfg.minFVGPoints         = 15.0 / cfg.pointSize;
         cfg.stopBufferPoints     = 25.0 / cfg.pointSize;
         cfg.minStopPoints        = 30.0 / cfg.pointSize;
         cfg.maxStopPoints        = 220.0 / cfg.pointSize;
         cfg.minAsianRangePoints  = 40.0 / cfg.pointSize;
         cfg.maxAsianRangePoints  = 260.0 / cfg.pointSize;
         cfg.maxSpreadPoints      = 4.5 / cfg.pointSize;
         return true;
      }
      if(StringFind(upper, "SPX") >= 0 || StringFind(upper, "US500") >= 0 || StringFind(upper, "ES") >= 0)
      {
         cfg.isIndex       = true;
         cfg.baseCurrency  = "USD";
         cfg.quoteCurrency = "USD";
         cfg.equityGroup   = "USD-EQUITY";
         cfg.pipSize       = 1.0;
         cfg.minFVGPoints         = 4.0 / cfg.pointSize;
         cfg.stopBufferPoints     = 6.0 / cfg.pointSize;
         cfg.minStopPoints        = 8.0 / cfg.pointSize;
         cfg.maxStopPoints        = 55.0 / cfg.pointSize;
         cfg.minAsianRangePoints  = 10.0 / cfg.pointSize;
         cfg.maxAsianRangePoints  = 75.0 / cfg.pointSize;
         cfg.maxSpreadPoints      = 1.2 / cfg.pointSize;
         return true;
      }
      if(StringFind(upper, "GER40") >= 0 || StringFind(upper, "DAX") >= 0 || StringFind(upper, "DE40") >= 0)
      {
         cfg.isIndex       = true;
         cfg.baseCurrency  = "EUR";
         cfg.quoteCurrency = "EUR";
         cfg.pipSize       = 1.0;
         cfg.minFVGPoints         = 15.0 / cfg.pointSize;
         cfg.stopBufferPoints     = 20.0 / cfg.pointSize;
         cfg.minStopPoints        = 25.0 / cfg.pointSize;
         cfg.maxStopPoints        = 180.0 / cfg.pointSize;
         cfg.minAsianRangePoints  = 30.0 / cfg.pointSize;
         cfg.maxAsianRangePoints  = 220.0 / cfg.pointSize;
         cfg.maxSpreadPoints      = 4.0 / cfg.pointSize;
         return true;
      }
      if(StringFind(upper, "UK100") >= 0 || StringFind(upper, "FTSE") >= 0)
      {
         cfg.isIndex       = true;
         cfg.baseCurrency  = "GBP";
         cfg.quoteCurrency = "GBP";
         cfg.pipSize       = 1.0;
         cfg.minFVGPoints         = 8.0 / cfg.pointSize;
         cfg.stopBufferPoints     = 12.0 / cfg.pointSize;
         cfg.minStopPoints        = 15.0 / cfg.pointSize;
         cfg.maxStopPoints        = 100.0 / cfg.pointSize;
         cfg.minAsianRangePoints  = 20.0 / cfg.pointSize;
         cfg.maxAsianRangePoints  = 130.0 / cfg.pointSize;
         cfg.maxSpreadPoints      = 3.0 / cfg.pointSize;
         return true;
      }

      // 3. Energies (Crude Oil, NatGas)
      if(StringFind(upper, "USOIL") >= 0 || StringFind(upper, "WTI") >= 0 || StringFind(upper, "CRUDE") >= 0 || StringFind(upper, "UKOIL") >= 0 || StringFind(upper, "BRN") >= 0)
      {
         cfg.isEnergy      = true;
         cfg.baseCurrency  = "USD";
         cfg.quoteCurrency = "USD";
         cfg.pipSize       = 0.01;
         cfg.minFVGPoints         = 0.20 / cfg.pointSize;
         cfg.stopBufferPoints     = 0.30 / cfg.pointSize;
         cfg.minStopPoints        = 0.40 / cfg.pointSize;
         cfg.maxStopPoints        = 2.80 / cfg.pointSize;
         cfg.minAsianRangePoints  = 0.50 / cfg.pointSize;
         cfg.maxAsianRangePoints  = 4.50 / cfg.pointSize;
         cfg.maxSpreadPoints      = 0.10 / cfg.pointSize;
         return true;
      }
      if(StringFind(upper, "XNG") >= 0 || StringFind(upper, "NATGAS") >= 0 || upper == "NG")
      {
         cfg.isEnergy      = true;
         cfg.baseCurrency  = "USD";
         cfg.quoteCurrency = "USD";
         cfg.pipSize       = 0.01;
         cfg.minFVGPoints         = 0.03 / cfg.pointSize;
         cfg.stopBufferPoints     = 0.05 / cfg.pointSize;
         cfg.minStopPoints        = 0.06 / cfg.pointSize;
         cfg.maxStopPoints        = 0.40 / cfg.pointSize;
         cfg.minAsianRangePoints  = 0.08 / cfg.pointSize;
         cfg.maxAsianRangePoints  = 0.60 / cfg.pointSize;
         cfg.maxSpreadPoints      = 0.02 / cfg.pointSize;
         return true;
      }

      // 4. Forex
      cfg.isForex = true;
      if(StringLen(upper) >= 6)
      {
         cfg.baseCurrency  = StringSubstr(upper, 0, 3);
         cfg.quoteCurrency = StringSubstr(upper, 3, 3);
      }
      else
      {
         cfg.baseCurrency  = (string)SymbolInfoString(sym, SYMBOL_CURRENCY_BASE);
         cfg.quoteCurrency = (string)SymbolInfoString(sym, SYMBOL_CURRENCY_PROFIT);
      }

      // JPY pairs
      if(cfg.quoteCurrency == "JPY" || StringFind(upper, "JPY") >= 0)
      {
         cfg.pipSize              = 0.01;
         double onePipPoints      = cfg.pipSize / cfg.pointSize;
         cfg.minFVGPoints         = 4.0 * onePipPoints;
         cfg.stopBufferPoints     = 10.0 * onePipPoints;
         cfg.minStopPoints        = 10.0 * onePipPoints;
         cfg.maxStopPoints        = 50.0 * onePipPoints;
         cfg.minAsianRangePoints  = 18.0 * onePipPoints;
         cfg.maxAsianRangePoints  = 90.0 * onePipPoints;
         cfg.maxSpreadPoints      = 3.0 * onePipPoints;
         return true;
      }

      // Standard Forex pairs
      cfg.pipSize              = (cfg.digits == 5 || cfg.digits == 4 ? 0.0001 : 0.0001);
      double onePipPoints      = cfg.pipSize / cfg.pointSize;

      cfg.minFVGPoints         = 3.0 * onePipPoints;
      cfg.stopBufferPoints     = 10.0 * onePipPoints;
      cfg.minStopPoints        = 8.0 * onePipPoints;
      cfg.maxStopPoints        = 45.0 * onePipPoints;
      cfg.minAsianRangePoints  = 15.0 * onePipPoints;
      cfg.maxAsianRangePoints  = 80.0 * onePipPoints;
      cfg.maxSpreadPoints      = 2.5 * onePipPoints;

      return true;
   }
};
