//+------------------------------------------------------------------+
//|                                              ChartVisualizer.mqh |
//|        On-Chart Graphic Objects Engine for Terminal-Emerald      |
//|                                  Copyright 2026, Quant Developer |
//+------------------------------------------------------------------+
#property strict

//--- Terminal-Emerald Palette Constants
#define COLOR_EMERALD_ACCENT  C'0,212,126'   // #00d47e (Neon Emerald)
#define COLOR_BULL_ZONE       C'0,230,118'   // #00e676 (Bullish green)
#define COLOR_BEAR_ZONE       C'255,82,82'   // #ff5252 (Bearish coral red)

//--- Prefixes
#define PREFIX_ASIAN_BOX      "LS_Asian_"
#define PREFIX_POI_ZONE       "LS_POI_"
#define PREFIX_TRADE_LINE     "LS_Trade_"

//+------------------------------------------------------------------+
//| Helper: Format Price Using Symbol Digits                         |
//+------------------------------------------------------------------+
string FormatChartPrice(const string symbol, const double price)
{
   int digits = (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS);
   if(digits <= 0) digits = 5;
   return DoubleToString(price, digits);
}

//+------------------------------------------------------------------+
//| Draw or Update Asian Range Box on Chart (No Flicker)             |
//+------------------------------------------------------------------+
void DrawChartAsianRange(long chartId, string symbol, datetime startTime, datetime endTime, double highPrice, double lowPrice)
{
   if(startTime <= 0 || endTime <= 0 || highPrice <= lowPrice) return;

   string name = PREFIX_ASIAN_BOX + symbol + "_" + IntegerToString((long)startTime);
   if(ObjectFind(chartId, name) >= 0)
   {
      ObjectMove(chartId, name, 0, startTime, highPrice);
      ObjectMove(chartId, name, 1, endTime, lowPrice);
   }
   else
   {
      if(!ObjectCreate(chartId, name, OBJ_RECTANGLE, 0, startTime, highPrice, endTime, lowPrice))
      {
         PrintFormat("[VISUAL WARNING] ObjectCreate failed for %s (Error: %d)", name, GetLastError());
         return;
      }
      ObjectSetInteger(chartId, name, OBJPROP_COLOR, COLOR_EMERALD_ACCENT);
      ObjectSetInteger(chartId, name, OBJPROP_BGCOLOR, COLOR_EMERALD_ACCENT);
      ObjectSetInteger(chartId, name, OBJPROP_STYLE, STYLE_SOLID);
      ObjectSetInteger(chartId, name, OBJPROP_WIDTH, 2);
      ObjectSetInteger(chartId, name, OBJPROP_FILL, true);
      ObjectSetInteger(chartId, name, OBJPROP_BACK, true);
      ObjectSetInteger(chartId, name, OBJPROP_SELECTABLE, false);
   }

   ObjectSetString(chartId, name, OBJPROP_TOOLTIP,
                   StringFormat("Asian Range [%s]\nHigh: %s\nLow: %s",
                                symbol, FormatChartPrice(symbol, highPrice), FormatChartPrice(symbol, lowPrice)));
}

//+------------------------------------------------------------------+
//| Draw or Update High-Timeframe POI Zone (Compact Origin Box)      |
//+------------------------------------------------------------------+
void DrawChartPOIZone(long chartId, string symbol, string zoneId, bool isBullish, datetime startTime, datetime endTime, double topPrice, double bottomPrice, string poiLabel = "POI")
{
   if(startTime <= 0 || endTime <= 0 || topPrice <= bottomPrice) return;

   string name = PREFIX_POI_ZONE + symbol + "_" + zoneId;
   color zoneCol = isBullish ? COLOR_BULL_ZONE : COLOR_BEAR_ZONE;

   if(ObjectFind(chartId, name) >= 0)
   {
      ObjectMove(chartId, name, 0, startTime, topPrice);
      ObjectMove(chartId, name, 1, endTime, bottomPrice);
      ObjectSetInteger(chartId, name, OBJPROP_COLOR, zoneCol);
      ObjectSetInteger(chartId, name, OBJPROP_BGCOLOR, zoneCol);
   }
   else
   {
      if(!ObjectCreate(chartId, name, OBJ_RECTANGLE, 0, startTime, topPrice, endTime, bottomPrice))
      {
         PrintFormat("[VISUAL WARNING] ObjectCreate failed for %s (Error: %d)", name, GetLastError());
         return;
      }
      ObjectSetInteger(chartId, name, OBJPROP_COLOR, zoneCol);
      ObjectSetInteger(chartId, name, OBJPROP_BGCOLOR, zoneCol);
      ObjectSetInteger(chartId, name, OBJPROP_STYLE, STYLE_DASH);
      ObjectSetInteger(chartId, name, OBJPROP_WIDTH, 1);
      ObjectSetInteger(chartId, name, OBJPROP_FILL, true);
      ObjectSetInteger(chartId, name, OBJPROP_BACK, true);
      ObjectSetInteger(chartId, name, OBJPROP_SELECTABLE, false);
   }

   ObjectSetString(chartId, name, OBJPROP_TOOLTIP,
                   StringFormat("%s [%s %s]\nTop: %s\nBottom: %s",
                                poiLabel, symbol, isBullish ? "BULLISH" : "BEARISH",
                                FormatChartPrice(symbol, topPrice), FormatChartPrice(symbol, bottomPrice)));
}

//+------------------------------------------------------------------+
//| Draw Active Trade Levels (Entry, SL, TP1, TP2)                   |
//+------------------------------------------------------------------+
void DrawChartTradeLevels(long chartId, string symbol, ulong ticket, int direction, double entry, double sl, double tp1, double tp2)
{
   datetime now = TimeCurrent();
   if(now == 0) return;
   datetime horizon = now + 4 * 3600; // extend 4 hours into future
   string dirStr = (direction == 0 ? "BUY" : "SELL");

   string pfx = PREFIX_TRADE_LINE + IntegerToString((long)ticket) + "_";

   // 1. Entry Line (Neutral Neon Emerald)
   string entryName = pfx + "ENTRY";
   if(ObjectFind(chartId, entryName) >= 0) ObjectDelete(chartId, entryName);
   if(ObjectCreate(chartId, entryName, OBJ_TREND, 0, now, entry, horizon, entry))
   {
      ObjectSetInteger(chartId, entryName, OBJPROP_COLOR, COLOR_EMERALD_ACCENT);
      ObjectSetInteger(chartId, entryName, OBJPROP_WIDTH, 2);
      ObjectSetInteger(chartId, entryName, OBJPROP_STYLE, STYLE_SOLID);
      ObjectSetInteger(chartId, entryName, OBJPROP_RAY_RIGHT, true);
      ObjectSetString(chartId, entryName, OBJPROP_TOOLTIP,
                      StringFormat("ENTRY %s #%I64u: %s", dirStr, ticket, FormatChartPrice(symbol, entry)));
   }

   // 2. Stop Loss (Bearish Coral Red)
   if(sl > 0)
   {
      string slName = pfx + "SL";
      if(ObjectFind(chartId, slName) >= 0) ObjectDelete(chartId, slName);
      if(ObjectCreate(chartId, slName, OBJ_TREND, 0, now, sl, horizon, sl))
      {
         ObjectSetInteger(chartId, slName, OBJPROP_COLOR, COLOR_BEAR_ZONE);
         ObjectSetInteger(chartId, slName, OBJPROP_WIDTH, 2);
         ObjectSetInteger(chartId, slName, OBJPROP_STYLE, STYLE_DASHDOT);
         ObjectSetInteger(chartId, slName, OBJPROP_RAY_RIGHT, true);
         ObjectSetString(chartId, slName, OBJPROP_TOOLTIP,
                         StringFormat("SL #%I64u: %s", ticket, FormatChartPrice(symbol, sl)));
      }
   }

   // 3. Take Profit 1 (Bullish Green)
   if(tp1 > 0)
   {
      string tp1Name = pfx + "TP1";
      if(ObjectFind(chartId, tp1Name) >= 0) ObjectDelete(chartId, tp1Name);
      if(ObjectCreate(chartId, tp1Name, OBJ_TREND, 0, now, tp1, horizon, tp1))
      {
         ObjectSetInteger(chartId, tp1Name, OBJPROP_COLOR, COLOR_BULL_ZONE);
         ObjectSetInteger(chartId, tp1Name, OBJPROP_WIDTH, 2);
         ObjectSetInteger(chartId, tp1Name, OBJPROP_STYLE, STYLE_DASH);
         ObjectSetInteger(chartId, tp1Name, OBJPROP_RAY_RIGHT, true);
         ObjectSetString(chartId, tp1Name, OBJPROP_TOOLTIP,
                         StringFormat("TP1 #%I64u: %s", ticket, FormatChartPrice(symbol, tp1)));
      }
   }

   // 4. Take Profit 2 (Bullish Green)
   if(tp2 > 0)
   {
      string tp2Name = pfx + "TP2";
      if(ObjectFind(chartId, tp2Name) >= 0) ObjectDelete(chartId, tp2Name);
      if(ObjectCreate(chartId, tp2Name, OBJ_TREND, 0, now, tp2, horizon, tp2))
      {
         ObjectSetInteger(chartId, tp2Name, OBJPROP_COLOR, COLOR_BULL_ZONE);
         ObjectSetInteger(chartId, tp2Name, OBJPROP_WIDTH, 1);
         ObjectSetInteger(chartId, tp2Name, OBJPROP_STYLE, STYLE_DOT);
         ObjectSetInteger(chartId, tp2Name, OBJPROP_RAY_RIGHT, true);
         ObjectSetString(chartId, tp2Name, OBJPROP_TOOLTIP,
                         StringFormat("TP2 #%I64u: %s", ticket, FormatChartPrice(symbol, tp2)));
      }
   }
}

//+------------------------------------------------------------------+
//| Remove Expired Visual Objects (> 3 Days Past End Time)           |
//+------------------------------------------------------------------+
void CleanupOldChartVisuals(long chartId)
{
   datetime now = TimeCurrent();
   if(now == 0) return;

   datetime threshold = now - 3 * 86400;
   int total = ObjectsTotal(chartId, 0, -1);
   for(int i = total - 1; i >= 0; i--)
   {
      string name = ObjectName(chartId, i, 0, -1);
      if(StringFind(name, "LS_") == 0)
      {
         // Prefer anchor point 1 (end time) so active HTF POIs formed >3d ago are not deleted
         datetime endTime   = (datetime)ObjectGetInteger(chartId, name, OBJPROP_TIME, 1);
         datetime startTime = (datetime)ObjectGetInteger(chartId, name, OBJPROP_TIME, 0);
         datetime refTime   = (endTime > 0 ? endTime : startTime);
         if(refTime > 0 && refTime < threshold)
         {
            ObjectDelete(chartId, name);
         }
      }
   }
}

//+------------------------------------------------------------------+
//| Remove All EA Visual Objects on Deinit                           |
//+------------------------------------------------------------------+
void ClearAllChartVisuals(long chartId)
{
   int total = ObjectsTotal(chartId, 0, -1);
   for(int i = total - 1; i >= 0; i--)
   {
      string name = ObjectName(chartId, i, 0, -1);
      if(StringFind(name, "LS_") == 0)
      {
         ObjectDelete(chartId, name);
      }
   }
}
