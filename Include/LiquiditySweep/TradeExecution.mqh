//+------------------------------------------------------------------+
//|                                               TradeExecution.mqh |
//|          Session-Based Multi-Asset Liquidity Sweep Strategy v2.4 |
//|          Module 9: Order Routing, Error Handling & Order Deletion|
//|                                  Copyright 2026, Quant Developer |
//+------------------------------------------------------------------+
#property copyright "Quant Developer"
#property link      ""
#property strict

#include "Defines.mqh"
#include "Inputs.mqh"

//+------------------------------------------------------------------+
//| Trade Execution & Order Routing Class                            |
//+------------------------------------------------------------------+
class CTradeExecution
{
public:
   //--- Select valid filling mode supported by the symbol
   static ENUM_ORDER_TYPE_FILLING GetSymbolFillingMode(string symbol)
   {
      uint filling = (uint)SymbolInfoInteger(symbol, SYMBOL_FILLING_MODE);
      if((filling & SYMBOL_FILLING_FOK) != 0)     return ORDER_FILLING_FOK;
      if((filling & SYMBOL_FILLING_IOC) != 0)     return ORDER_FILLING_IOC;
      return ORDER_FILLING_RETURN;
   }

   //--- Place Buy/Sell Limit Order with Full Error Handling & Retry Logic
   static bool PlaceLimitOrder(string symbol, bool isBullish, double entryPrice, double slPrice,
                               double lotSize, ulong magic, string comment, ulong &outOrderTicket, string &errorMsg)
   {
      outOrderTicket = 0;
      errorMsg = "";

      int digits = (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS);
      entryPrice = NormalizeDouble(entryPrice, digits);
      slPrice    = NormalizeDouble(slPrice, digits);

      // Compute broker hard TP at InpTP2_RR (2:1 by default) so broker TP matches TP2 target
      double riskDist = MathAbs(entryPrice - slPrice);
      double tpPrice = (isBullish ? (entryPrice + InpTP2_RR * riskDist) : (entryPrice - InpTP2_RR * riskDist));
      tpPrice = NormalizeDouble(tpPrice, digits);

      ENUM_ORDER_TYPE orderType = (isBullish ? ORDER_TYPE_BUY_LIMIT : ORDER_TYPE_SELL_LIMIT);

      MqlTradeRequest request;
      MqlTradeResult  result;

      int maxRetries = 3;
      for(int attempt = 1; attempt <= maxRetries; attempt++)
      {
         ZeroMemory(request);
         ZeroMemory(result);

         request.action       = TRADE_ACTION_PENDING;
         request.symbol       = symbol;
         request.volume       = lotSize;
         request.price        = entryPrice;
         request.sl           = slPrice;
         request.tp           = tpPrice;
         request.type         = orderType;
         request.type_filling = GetSymbolFillingMode(symbol);
         request.type_time    = ORDER_TIME_GTC;
         request.magic        = magic;
         request.comment      = comment;

         if(OrderSend(request, result))
         {
            if(result.retcode == TRADE_RETCODE_DONE || result.retcode == TRADE_RETCODE_PLACED)
            {
               outOrderTicket = result.order;
               PrintFormat("[ORDER PLACED] %s %s Limit #%I64u | Vol: %.2f | Entry: %.*f | SL: %.*f | TP: %.*f",
                           symbol, (isBullish ? "BUY" : "SELL"), outOrderTicket, lotSize, digits, entryPrice, digits, slPrice, digits, tpPrice);
               return true;
            }
         }

         // Analyze failure retcode
         errorMsg = StringFormat("Attempt %d failed (RetCode: %u - %s)",
                                 attempt, result.retcode, GetRetcodeDescription(result.retcode));

         // Retryable conditions
         if(result.retcode == TRADE_RETCODE_REQUOTE ||
            result.retcode == TRADE_RETCODE_PRICE_OFF ||
            result.retcode == TRADE_RETCODE_CONNECTION ||
            result.retcode == TRADE_RETCODE_TIMEOUT)
         {
            PrintFormat("[RETRY] %s %s Limit: %s. Retrying in 250ms...", symbol, (isBullish ? "BUY" : "SELL"), errorMsg);
            Sleep(250);
            continue;
         }

         // Non-retryable error (e.g. invalid stops, market closed, trade disabled)
         PrintFormat("[EXEC ERROR] Non-retryable error placing %s order: %s", symbol, errorMsg);
         break;
      }

      return false;
   }

   //--- Cancel Pending Limit Order
   static bool CancelPendingOrder(ulong orderTicket, string reason, string &errorMsg)
   {
      if(orderTicket == 0) return false;
      if(!OrderSelect(orderTicket))
      {
         errorMsg = "Order no longer pending";
         return true; // Already filled or gone
      }

      MqlTradeRequest request;
      MqlTradeResult  result;
      ZeroMemory(request);
      ZeroMemory(result);

      request.action = TRADE_ACTION_REMOVE;
      request.order  = orderTicket;

      int maxRetries = 3;
      for(int attempt = 1; attempt <= maxRetries; attempt++)
      {
         if(OrderSend(request, result))
         {
            if(result.retcode == TRADE_RETCODE_DONE)
            {
               PrintFormat("[ORDER CANCELLED] Order #%I64u cancelled. Reason: %s", orderTicket, reason);
               return true;
            }
         }

         errorMsg = StringFormat("Cancel attempt %d failed (RetCode: %u - %s)",
                                 attempt, result.retcode, GetRetcodeDescription(result.retcode));
         Sleep(200);
      }

      PrintFormat("[CANCEL ERROR] Failed to cancel order #%I64u: %s", orderTicket, errorMsg);
      return false;
   }

   //--- Execute Partial Position Close (75% at 1:2 R:R)
   static bool ClosePositionPartial(ulong positionTicket, string symbol, double closeVolume, string &errorMsg)
   {
      if(positionTicket == 0 || closeVolume <= 0.0) return false;

      long posType = PositionGetInteger(POSITION_TYPE);
      ENUM_ORDER_TYPE closeOrderType = (posType == POSITION_TYPE_BUY ? ORDER_TYPE_SELL : ORDER_TYPE_BUY);
      double closePrice = (posType == POSITION_TYPE_BUY ? SymbolInfoDouble(symbol, SYMBOL_BID) : SymbolInfoDouble(symbol, SYMBOL_ASK));

      MqlTradeRequest request;
      MqlTradeResult  result;

      int maxRetries = 3;
      for(int attempt = 1; attempt <= maxRetries; attempt++)
      {
         ZeroMemory(request);
         ZeroMemory(result);

         request.action       = TRADE_ACTION_DEAL;
         request.position     = positionTicket;
         request.symbol       = symbol;
         request.volume       = closeVolume;
         request.price        = closePrice;
         request.type         = closeOrderType;
         request.type_filling = GetSymbolFillingMode(symbol);
         request.magic        = PositionGetInteger(POSITION_MAGIC);
         request.comment      = "75% TP1 at 1:2 R:R";

         if(OrderSend(request, result))
         {
            if(result.retcode == TRADE_RETCODE_DONE)
            {
               PrintFormat("[PARTIAL CLOSE] Closed %.2f lots on Position #%I64u at %.*f (75%% Partial TP1)",
                           closeVolume, positionTicket, (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS), closePrice);
               return true;
            }
         }

         errorMsg = StringFormat("Partial close attempt %d failed (RetCode: %u - %s)",
                                 attempt, result.retcode, GetRetcodeDescription(result.retcode));
         Sleep(200);
      }

      return false;
   }

   //--- Modify Position Stop Loss (Move to Breakeven)
   static bool ModifyPositionSL(ulong positionTicket, string symbol, double newSL, string &errorMsg)
   {
      if(positionTicket == 0) return false;

      int digits = (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS);
      newSL = NormalizeDouble(newSL, digits);
      double currentTP = PositionGetDouble(POSITION_TP);

      MqlTradeRequest request;
      MqlTradeResult  result;

      int maxRetries = 3;
      for(int attempt = 1; attempt <= maxRetries; attempt++)
      {
         ZeroMemory(request);
         ZeroMemory(result);

         request.action   = TRADE_ACTION_SLTP;
         request.position = positionTicket;
         request.symbol   = symbol;
         request.sl       = newSL;
         request.tp       = currentTP;

         if(OrderSend(request, result))
         {
            if(result.retcode == TRADE_RETCODE_DONE)
            {
               PrintFormat("[SL MODIFIED] Position #%I64u SL moved to Breakeven (%.*f)",
                           positionTicket, digits, newSL);
               return true;
            }
         }

         errorMsg = StringFormat("Modify SL attempt %d failed (RetCode: %u - %s)",
                                 attempt, result.retcode, GetRetcodeDescription(result.retcode));
         Sleep(200);
      }

      return false;
   }

   //--- Close Remaining Position (100% of remaining volume at TP2 1:3 R:R)
   static bool ClosePositionFull(ulong positionTicket, string symbol, string comment, string &errorMsg)
   {
      if(positionTicket == 0) return false;

      double vol = PositionGetDouble(POSITION_VOLUME);
      long posType = PositionGetInteger(POSITION_TYPE);
      ENUM_ORDER_TYPE closeOrderType = (posType == POSITION_TYPE_BUY ? ORDER_TYPE_SELL : ORDER_TYPE_BUY);
      double closePrice = (posType == POSITION_TYPE_BUY ? SymbolInfoDouble(symbol, SYMBOL_BID) : SymbolInfoDouble(symbol, SYMBOL_ASK));

      MqlTradeRequest request;
      MqlTradeResult  result;

      int maxRetries = 3;
      for(int attempt = 1; attempt <= maxRetries; attempt++)
      {
         ZeroMemory(request);
         ZeroMemory(result);

         request.action       = TRADE_ACTION_DEAL;
         request.position     = positionTicket;
         request.symbol       = symbol;
         request.volume       = vol;
         request.price        = closePrice;
         request.type         = closeOrderType;
         request.type_filling = GetSymbolFillingMode(symbol);
         request.magic        = PositionGetInteger(POSITION_MAGIC);
         request.comment      = comment;

         if(OrderSend(request, result))
         {
            if(result.retcode == TRADE_RETCODE_DONE)
            {
               PrintFormat("[FULL CLOSE] Closed %.2f lots on Position #%I64u at %.*f (%s)",
                           vol, positionTicket, (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS), closePrice, comment);
               return true;
            }
         }

         errorMsg = StringFormat("Full close attempt %d failed (RetCode: %u - %s)",
                                 attempt, result.retcode, GetRetcodeDescription(result.retcode));
         Sleep(200);
      }

      return false;
   }

   //--- Translate MT5 Retcode into human-readable description
   static string GetRetcodeDescription(uint retcode)
   {
      switch(retcode)
      {
         case TRADE_RETCODE_DONE:             return "Request completed";
         case TRADE_RETCODE_PLACED:           return "Order placed";
         case TRADE_RETCODE_REQUOTE:          return "Requote";
         case TRADE_RETCODE_REJECT:           return "Request rejected";
         case TRADE_RETCODE_CANCEL:           return "Request canceled by trader";
         case TRADE_RETCODE_PRICE_OFF:        return "Off quotes";
         case TRADE_RETCODE_INVALID_STOPS:    return "Invalid stops";
         case TRADE_RETCODE_TRADE_DISABLED:   return "Trade disabled";
         case TRADE_RETCODE_MARKET_CLOSED:    return "Market closed";
         case TRADE_RETCODE_NO_MONEY:         return "Not enough money";
         case TRADE_RETCODE_PRICE_CHANGED:    return "Prices changed";
         case TRADE_RETCODE_LIMIT_ORDERS:     return "Pending orders limit reached";
         case TRADE_RETCODE_LIMIT_VOLUME:     return "Volume limit reached";
         case TRADE_RETCODE_CONNECTION:       return "No connection";
         case TRADE_RETCODE_TIMEOUT:          return "Request timed out";
         default:                             return StringFormat("Retcode %u", retcode);
      }
   }
};
