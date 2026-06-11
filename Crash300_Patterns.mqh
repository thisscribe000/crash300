//+------------------------------------------------------------------+
//|                                               Crash300_Patterns.mqh |
//|                      Bearish Rejection + Confirmation Detection       |
//|                           For Crash 300 Index Spike-Catching Strategy |
//+------------------------------------------------------------------+
#property copyright "Crash300 EA"
#property version   "1.00"


//+------------------------------------------------------------------+
//| Class CBearishPattern                                             |
//| Detects bearish rejection candles and confirmation break.         |
//+------------------------------------------------------------------+
class CBearishPattern
{
protected:
   string            m_symbol;

public:
   void              CBearishPattern();
   void              ~CBearishPattern();

   void              Init();

   bool              IsBearishRejection(int shift, double &outHigh, double &outLow,
                                        double &outOpen, double &outClose);
   bool              IsBearishRejection(int shift);

   bool              IsConfirmed(int rejectionShift);

   bool              FindValidPattern(int &rejectionShift, int &confirmationShift,
                                      int maxLookback = 5);

protected:
   bool              IsWickLongerThanBody(double high, double low, double open, double close);
};

//+------------------------------------------------------------------+
//| Constructor                                                       |
//+------------------------------------------------------------------+
void CBearishPattern::CBearishPattern()
{
   m_symbol = "";
}

//+------------------------------------------------------------------+
//| Destructor                                                        |
//+------------------------------------------------------------------+
void CBearishPattern::~CBearishPattern()
{
}

//+------------------------------------------------------------------+
//| Initialize                                                        |
//+------------------------------------------------------------------+
void CBearishPattern::Init()
{
   m_symbol = _Symbol;
}

//+------------------------------------------------------------------+
//| Check for bearish rejection candle (returns OHLC)                 |
//+------------------------------------------------------------------+
bool CBearishPattern::IsBearishRejection(int shift, double &outHigh, double &outLow,
                                          double &outOpen, double &outClose)
{
   double openArr[], highArr[], lowArr[], closeArr[];
   ArraySetAsSeries(openArr, true);
   ArraySetAsSeries(highArr, true);
   ArraySetAsSeries(lowArr, true);
   ArraySetAsSeries(closeArr, true);

   int oCopied = CopyOpen(m_symbol, PERIOD_M1, shift, 1, openArr);
   int hCopied = CopyHigh(m_symbol, PERIOD_M1, shift, 1, highArr);
   int lCopied = CopyLow(m_symbol, PERIOD_M1, shift, 1, lowArr);
   int cCopied = CopyClose(m_symbol, PERIOD_M1, shift, 1, closeArr);

   if (oCopied < 1 || hCopied < 1 || lCopied < 1 || cCopied < 1)
      return false;

   outOpen = openArr[0];
   outHigh = highArr[0];
   outLow = lowArr[0];
   outClose = closeArr[0];

   return IsBearishRejection(shift);
}

//+------------------------------------------------------------------+
//| Check if candle at shift is a bearish rejection (simple version)  |
//+------------------------------------------------------------------+
bool CBearishPattern::IsBearishRejection(int shift)
{
   double openArr[], highArr[], lowArr[], closeArr[];
   ArraySetAsSeries(openArr, true);
   ArraySetAsSeries(highArr, true);
   ArraySetAsSeries(lowArr, true);
   ArraySetAsSeries(closeArr, true);

   int oCopied = CopyOpen(m_symbol, PERIOD_M1, shift, 1, openArr);
   int hCopied = CopyHigh(m_symbol, PERIOD_M1, shift, 1, highArr);
   int lCopied = CopyLow(m_symbol, PERIOD_M1, shift, 1, lowArr);
   int cCopied = CopyClose(m_symbol, PERIOD_M1, shift, 1, closeArr);

   if (oCopied < 1 || hCopied < 1 || lCopied < 1 || cCopied < 1)
   {
      Print("Patterns: Failed to read data for shift ", shift);
      return false;
   }

   double open = openArr[0];
   double high = highArr[0];
   double low = lowArr[0];
   double close = closeArr[0];

   return IsWickLongerThanBody(high, low, open, close);
}

//+------------------------------------------------------------------+
//| Core rejection logic                                              |
//+------------------------------------------------------------------+
bool CBearishPattern::IsWickLongerThanBody(double high, double low, double open, double close)
{
   if (close >= open) return false;

   double body = open - close;
   if (body <= 0) return false;

   double upperWick = high - open;
   if (upperWick <= 0) return false;

   return (upperWick > body);
}

//+------------------------------------------------------------------+
//| Check if candle at rejectionShift+1 confirmed the rejection       |
//+------------------------------------------------------------------+
bool CBearishPattern::IsConfirmed(int rejectionShift)
{
   int confirmationShift = rejectionShift - 1;
   if (confirmationShift < 0) confirmationShift = 0;

   double rejectLowArr[];
   ArraySetAsSeries(rejectLowArr, true);
   int lCopied = CopyLow(m_symbol, PERIOD_M1, rejectionShift, 1, rejectLowArr);
   if (lCopied < 1) return false;

   double rejectionLow = rejectLowArr[0];

   if (confirmationShift == 0)
   {
      double bid = SymbolInfoDouble(m_symbol, SYMBOL_BID);
      return (bid <= rejectionLow);
   }
   else
   {
      double confirmLowArr[];
      ArraySetAsSeries(confirmLowArr, true);
      int cCopied = CopyLow(m_symbol, PERIOD_M1, confirmationShift, 1, confirmLowArr);
      if (cCopied < 1) return false;

      double confirmLow = confirmLowArr[0];
      return (confirmLow <= rejectionLow);
   }
}

//+------------------------------------------------------------------+
//| Find a valid bearish rejection + confirmation pattern             |
//| Returns true if pattern found, with shifts of rejection candle    |
//| and confirmation candle.                                          |
//| maxLookback: how far back to search for the pattern               |
//+------------------------------------------------------------------+
bool CBearishPattern::FindValidPattern(int &rejectionShift, int &confirmationShift,
                                        int maxLookback = 5)
{
   if (maxLookback < 2) maxLookback = 2;

   for (int i = 2; i <= maxLookback; i++)
   {
      if (IsBearishRejection(i))
      {
         int confirmShift = i - 1;
         if (IsConfirmed(i))
         {
            rejectionShift = i;
            confirmationShift = confirmShift;

            double high, low, open, close;
            IsBearishRejection(i, high, low, open, close);

            Print("Patterns: Valid pattern found. Rejection at shift ", i,
                  ", confirmed at shift ", confirmShift,
                  ". Rejection high=", DoubleToString(high, _Digits),
                  " low=", DoubleToString(low, _Digits));

            return true;
         }
      }
   }

   return false;
}
//+------------------------------------------------------------------+
