//+------------------------------------------------------------------+
//|                                              ExecutionLogger.mqh |
//|          Session-Based Multi-Asset Liquidity Sweep Strategy v2.4 |
//|          Comprehensive Stage-by-Stage CSV Audit & Execution Log  |
//|                                  Copyright 2026, Quant Developer |
//+------------------------------------------------------------------+
#property copyright "Quant Developer"
#property link      ""
#property strict

#include "Defines.mqh"

//+------------------------------------------------------------------+
//| Execution Stage Event Record                                     |
//+------------------------------------------------------------------+
struct ExecutionStageRecord
{
   datetime timestamp;
   string   symbol;
   string   dateStr;
   string   stage; // "ASIAN_RANGE", "BIAS_SNAPSHOT", "ZONE_TAP", "MSS_CONFIRMED", "FIB_POCKET", "PATTERN_CHOSEN", "ORDER_PLACED", "ORDER_FILLED", "ORDER_CANCELLED", "MODIFICATION_BE", "POSITION_CLOSED", "TRADE_SKIPPED"
   double   asianHigh;
   double   asianLow;
   string   bias;
   int      qualZonesCount;
   datetime tapTime;
   double   tapPrice;
   double   sweepExtreme;
   datetime mssTime;
   string   mssTF;
   double   mssPrice;
   double   dispBody;
   double   fib618;
   double   fib786;
   double   fib700;
   string   patternType;
   string   patternTF;
   double   entryPrice;
   double   stopLoss;
   double   lotSize;
   double   intendedRisk;
   double   actualRisk;
   ulong    orderTicket;
   ulong    posTicket;
   datetime fillTime;
   double   fillPrice;
   datetime modTime;
   string   modAction;
   datetime closeTime;
   double   closePrice;
   double   pnl;
   string   skipReason;
   string   note;
};

//+------------------------------------------------------------------+
//| Execution Logger Class                                           |
//+------------------------------------------------------------------+
class CExecutionLogger
{
private:
   string m_fileName;
   int    m_fileHandle;

public:
   CExecutionLogger() : m_fileName("LiquiditySweep\\execution_log.csv"), m_fileHandle(INVALID_HANDLE) {}

   bool Init()
   {
      FolderCreate("LiquiditySweep");
      // Open in append mode so EA restarts never erase historical trade confluences
      m_fileHandle = FileOpen(m_fileName, FILE_READ|FILE_WRITE|FILE_CSV|FILE_ANSI, ",");
      if(m_fileHandle == INVALID_HANDLE)
      {
         Print("[LOGGER ERROR] Failed to open CSV file: ", m_fileName);
         return false;
      }

      if(FileSize(m_fileHandle) == 0)
      {
         // Write CSV Header only when creating a new file
         FileWriteString(m_fileHandle, "Timestamp,Symbol,Date,Stage,AsianHigh,AsianLow,Bias,QualZonesCount,"
                                       "TapTime,TapPrice,SweepExtreme,MSSTime,MSSTF,MSSPrice,DispBody,"
                                       "Fib618,Fib786,Fib700,PatternType,PatternTF,EntryPrice,StopLoss,LotSize,"
                                       "IntendedRisk,ActualRisk,"
                                       "OrderTicket,PosTicket,FillTime,FillPrice,ModTime,ModAction,"
                                       "CloseTime,ClosePrice,PnL,SkipReason,Note\r\n");
         FileFlush(m_fileHandle);
      }
      else
      {
         FileSeek(m_fileHandle, 0, SEEK_END);
      }

      return true;
   }

   void Close()
   {
      if(m_fileHandle != INVALID_HANDLE)
      {
         FileClose(m_fileHandle);
         m_fileHandle = INVALID_HANDLE;
      }
   }

   //--- Append an execution stage event
   void LogStage(const ExecutionStageRecord &rec)
   {
      if(m_fileHandle == INVALID_HANDLE) Init();
      if(m_fileHandle == INVALID_HANDLE) return;

      int digits = (int)SymbolInfoInteger(rec.symbol, SYMBOL_DIGITS);
      if(digits <= 0) digits = 5;

      string safeSkip = rec.skipReason;
      StringReplace(safeSkip, ",", ";");
      string safeNote = rec.note;
      StringReplace(safeNote, ",", ";");

      string line = StringFormat("%s,%s,%s,%s,%.*f,%.*f,%s,%d,%s,%.*f,%.*f,%s,%s,%.*f,%.*f,%.*f,%.*f,%.*f,%s,%s,%.*f,%.*f,%.2f,%.2f,%.2f,%I64u,%I64u,%s,%.*f,%s,%s,%s,%.*f,%.2f,%s,%s\r\n",
                                 TimeToString(rec.timestamp > 0 ? rec.timestamp : TimeCurrent(), TIME_DATE|TIME_SECONDS),
                                 rec.symbol,
                                 rec.dateStr,
                                 rec.stage,
                                 digits, rec.asianHigh,
                                 digits, rec.asianLow,
                                 rec.bias,
                                 rec.qualZonesCount,
                                 (rec.tapTime > 0 ? TimeToString(rec.tapTime, TIME_DATE|TIME_MINUTES) : "NONE"),
                                 digits, rec.tapPrice,
                                 digits, rec.sweepExtreme,
                                 (rec.mssTime > 0 ? TimeToString(rec.mssTime, TIME_DATE|TIME_MINUTES) : "NONE"),
                                 rec.mssTF,
                                 digits, rec.mssPrice,
                                 digits, rec.dispBody,
                                 digits, rec.fib618,
                                 digits, rec.fib786,
                                 digits, rec.fib700,
                                 rec.patternType,
                                 rec.patternTF,
                                 digits, rec.entryPrice,
                                 digits, rec.stopLoss,
                                 rec.lotSize,
                                 rec.intendedRisk,
                                 rec.actualRisk,
                                 rec.orderTicket,
                                 rec.posTicket,
                                 (rec.fillTime > 0 ? TimeToString(rec.fillTime, TIME_DATE|TIME_MINUTES) : "NONE"),
                                 digits, rec.fillPrice,
                                 (rec.modTime > 0 ? TimeToString(rec.modTime, TIME_DATE|TIME_MINUTES) : "NONE"),
                                 rec.modAction,
                                 (rec.closeTime > 0 ? TimeToString(rec.closeTime, TIME_DATE|TIME_MINUTES) : "NONE"),
                                 digits, rec.closePrice,
                                 rec.pnl,
                                 safeSkip,
                                 safeNote);

      FileWriteString(m_fileHandle, line);
      FileFlush(m_fileHandle);
   }
};
