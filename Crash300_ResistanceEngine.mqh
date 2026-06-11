//+------------------------------------------------------------------+
//|                                           Crash300_ResistanceEngine.mqh |
//|                              Multi-timeframe Resistance Zone Engine     |
//|                           For Crash 300 Index Spike-Catching Strategy   |
//+------------------------------------------------------------------+
#property copyright "Crash300 EA"
#property version   "1.00"


//+------------------------------------------------------------------+
//| Structures                                                        |
//+------------------------------------------------------------------+
struct SwingHighInfo
{
   double            price;
   ENUM_TIMEFRAMES   timeframe;
};

struct ResistanceZone
{
   double            low;
   double            high;
   double            center;
   int               touchCount;
   int               m1Hits;
   int               m5Hits;
   int               m15Hits;
   int               crashCount;
   int               score;
   bool              active;
   datetime          invalidatedTime;
};

struct CrashInfo
{
   double            price;
   datetime          time;
   int               barIndex;
};

//+------------------------------------------------------------------+
//| Class CResistanceEngine                                           |
//+------------------------------------------------------------------+
class CResistanceEngine
{
protected:
   int               m_swingStrength;
   double            m_clusterDistance;
   int               m_minScore;
   double            m_crashMinRange;
   double            m_crashClosePct;
   int               m_barsM1;
   int               m_barsM5;
   int               m_barsM15;
   string            m_symbol;

   SwingHighInfo     m_swingHighs[];
   int               m_swingHighCount;
   ResistanceZone    m_zones[];
   int               m_zoneCount;
   CrashInfo         m_crashes[];
   int               m_crashCount;

   double            m_point;

public:
   void              CResistanceEngine();
   void              ~CResistanceEngine();

   void              Init(int swingStrength, double clusterDistance, int minScore,
                          double crashMinRange, double crashClosePct,
                          int barsM1 = 500, int barsM5 = 300, int barsM15 = 200);

   void              Scan();
   int               TotalZones() { return m_zoneCount; }
   bool              GetZone(int index, ResistanceZone &zone);
   int               FindZoneForPrice(double price);
   void              InvalidateZone(int index);
   void              InvalidateAll();
   bool              IsCrashRecent(int lookbackBars);

protected:
   void              DetectSwingHighs(ENUM_TIMEFRAMES tf, int bars);
   void              SortSwingHighs();
   void              BuildZones();
   void              ComputeZoneMetrics();
   void              DetectCrashes();
   int               CountTouches(int zoneIdx);
   int               CountTimeframeHits(int zoneIdx, ENUM_TIMEFRAMES tf);
   int               CountZoneCrashes(int zoneIdx);
   int               CalculateScore(const ResistanceZone &zone);
   bool              IsSwingHighAt(int shift, const double &high[], int totalBars);
   bool              IsCrashCandle(int shift);
   void              AddToArray(SwingHighInfo &arr[], int &count, double price, ENUM_TIMEFRAMES tf);
};

//+------------------------------------------------------------------+
//| Constructor                                                       |
//+------------------------------------------------------------------+
void CResistanceEngine::CResistanceEngine()
{
   m_swingHighCount = 0;
   m_zoneCount = 0;
   m_crashCount = 0;
   m_point = 0.0;
   m_symbol = "";
}

//+------------------------------------------------------------------+
//| Destructor                                                        |
//+------------------------------------------------------------------+
void CResistanceEngine::~CResistanceEngine()
{
   if (ArraySize(m_swingHighs) > 0) ArrayFree(m_swingHighs);
   if (ArraySize(m_zones) > 0) ArrayFree(m_zones);
   if (ArraySize(m_crashes) > 0) ArrayFree(m_crashes);
}

//+------------------------------------------------------------------+
//| Initialize parameters                                             |
//+------------------------------------------------------------------+
void CResistanceEngine::Init(int swingStrength, double clusterDistance, int minScore,
                              double crashMinRange, double crashClosePct,
                              int barsM1, int barsM5, int barsM15)
{
   m_swingStrength = swingStrength;
   m_clusterDistance = clusterDistance;
   m_minScore = minScore;
   m_crashMinRange = crashMinRange;
   m_crashClosePct = crashClosePct;
   m_barsM1 = barsM1;
   m_barsM5 = barsM5;
   m_barsM15 = barsM15;
   m_symbol = _Symbol;
   m_point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);

   ArrayResize(m_swingHighs, 1000);
   ArrayResize(m_zones, 200);
   ArrayResize(m_crashes, 100);
}

//+------------------------------------------------------------------+
//| Full scan of all timeframes                                       |
//+------------------------------------------------------------------+
void CResistanceEngine::Scan()
{
   Print("ResistanceEngine: Starting full scan");

   m_swingHighCount = 0;
   m_zoneCount = 0;
   m_crashCount = 0;

   int m1Total = Bars(m_symbol, PERIOD_M1);
   int m5Total = Bars(m_symbol, PERIOD_M5);
   int m15Total = Bars(m_symbol, PERIOD_M15);

   if (m1Total < m_barsM1 + m_swingStrength + 5)
   {
      Print("ResistanceEngine: Not enough M1 bars. Need ", m_barsM1 + m_swingStrength + 5, ", have ", m1Total);
      return;
   }

   if (m_point == 0.0) m_point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);

   DetectCrashes();

   DetectSwingHighs(PERIOD_M1, MathMin(m1Total, m_barsM1));
   DetectSwingHighs(PERIOD_M5, MathMin(m5Total, m_barsM5));
   DetectSwingHighs(PERIOD_M15, MathMin(m15Total, m_barsM15));

   SortSwingHighs();
   BuildZones();
   ComputeZoneMetrics();

   Print("ResistanceEngine: Scan complete. Zones found: ", m_zoneCount,
         ", Swing highs: ", m_swingHighCount,
         ", Crashes: ", m_crashCount);

   for (int i = 0; i < m_zoneCount; i++)
   {
      Print("ResistanceEngine: Zone #", i, " Low=", DoubleToString(m_zones[i].low, _Digits),
            " High=", DoubleToString(m_zones[i].high, _Digits),
            " Score=", m_zones[i].score,
            " Active=", m_zones[i].active,
            " Touches=", m_zones[i].touchCount,
            " M5Hits=", m_zones[i].m5Hits,
            " M15Hits=", m_zones[i].m15Hits,
            " Crashes=", m_zones[i].crashCount);
   }
}

//+------------------------------------------------------------------+
//| Detect swing highs on a given timeframe                           |
//+------------------------------------------------------------------+
void CResistanceEngine::DetectSwingHighs(ENUM_TIMEFRAMES tf, int bars)
{
   double highBuffer[];
   ArraySetAsSeries(highBuffer, true);

   int copied = CopyHigh(m_symbol, tf, 0, bars, highBuffer);
   if (copied < m_swingStrength * 2 + 5) return;

   int totalBars = copied;

   for (int i = m_swingStrength; i < totalBars - m_swingStrength; i++)
   {
      if (IsSwingHighAt(i, highBuffer, totalBars))
      {
         AddToArray(m_swingHighs, m_swingHighCount, highBuffer[i], tf);
      }
   }
}

//+------------------------------------------------------------------+
//| Check if candle at shift is a swing high                          |
//+------------------------------------------------------------------+
bool CResistanceEngine::IsSwingHighAt(int shift, const double &high[], int totalBars)
{
   double currentHigh = high[shift];

   for (int j = 1; j <= m_swingStrength; j++)
   {
      if (shift - j < 0) return false;
      if (currentHigh <= high[shift - j]) return false;
   }

   for (int j = 1; j <= m_swingStrength; j++)
   {
      if (shift + j >= totalBars) return false;
      if (currentHigh <= high[shift + j]) return false;
   }

   return true;
}

//+------------------------------------------------------------------+
//| Add a swing high to the array                                     |
//+------------------------------------------------------------------+
void CResistanceEngine::AddToArray(SwingHighInfo &arr[], int &count, double price, ENUM_TIMEFRAMES tf)
{
   int size = ArraySize(arr);
   if (count >= size)
   {
      ArrayResize(arr, size + 500);
   }
   arr[count].price = price;
   arr[count].timeframe = tf;
   count++;
}

//+------------------------------------------------------------------+
//| Sort swing highs by price ascending (bubble sort for simplicity)  |
//+------------------------------------------------------------------+
void CResistanceEngine::SortSwingHighs()
{
   for (int i = 0; i < m_swingHighCount - 1; i++)
   {
      int minIdx = i;
      for (int j = i + 1; j < m_swingHighCount; j++)
      {
         if (m_swingHighs[j].price < m_swingHighs[minIdx].price)
            minIdx = j;
      }
      if (minIdx != i)
      {
         SwingHighInfo tmp = m_swingHighs[i];
         m_swingHighs[i] = m_swingHighs[minIdx];
         m_swingHighs[minIdx] = tmp;
      }
   }
}

//+------------------------------------------------------------------+
//| Cluster swing highs into resistance zones                         |
//+------------------------------------------------------------------+
void CResistanceEngine::BuildZones()
{
   if (m_swingHighCount == 0) return;

   m_zoneCount = 0;
   int zoneSize = ArraySize(m_zones);

   int startIdx = 0;
   for (int i = 0; i < m_swingHighCount; i++)
   {
      if (i == startIdx) continue;

      if (MathAbs(m_swingHighs[i].price - m_swingHighs[startIdx].price) > m_clusterDistance)
      {
         if (m_zoneCount >= zoneSize)
         {
            zoneSize += 50;
            ArrayResize(m_zones, zoneSize);
         }

         double zoneLow = m_swingHighs[startIdx].price;
         double zoneHigh = m_swingHighs[startIdx].price;

         for (int j = startIdx; j < i; j++)
         {
            if (m_swingHighs[j].price < zoneLow) zoneLow = m_swingHighs[j].price;
            if (m_swingHighs[j].price > zoneHigh) zoneHigh = m_swingHighs[j].price;
         }

         m_zones[m_zoneCount].low = zoneLow;
         m_zones[m_zoneCount].high = zoneHigh;
         m_zones[m_zoneCount].center = (zoneLow + zoneHigh) / 2.0;
         m_zones[m_zoneCount].touchCount = 0;
         m_zones[m_zoneCount].m1Hits = 0;
         m_zones[m_zoneCount].m5Hits = 0;
         m_zones[m_zoneCount].m15Hits = 0;
         m_zones[m_zoneCount].crashCount = 0;
         m_zones[m_zoneCount].score = 0;
         m_zones[m_zoneCount].active = true;
         m_zones[m_zoneCount].invalidatedTime = 0;
         m_zoneCount++;

         startIdx = i;
      }
   }

   if (startIdx < m_swingHighCount)
   {
      if (m_zoneCount >= zoneSize)
      {
         zoneSize += 50;
         ArrayResize(m_zones, zoneSize);
      }

      double zoneLow = m_swingHighs[startIdx].price;
      double zoneHigh = m_swingHighs[startIdx].price;

      for (int j = startIdx; j < m_swingHighCount; j++)
      {
         if (m_swingHighs[j].price < zoneLow) zoneLow = m_swingHighs[j].price;
         if (m_swingHighs[j].price > zoneHigh) zoneHigh = m_swingHighs[j].price;
      }

      m_zones[m_zoneCount].low = zoneLow;
      m_zones[m_zoneCount].high = zoneHigh;
      m_zones[m_zoneCount].center = (zoneLow + zoneHigh) / 2.0;
      m_zones[m_zoneCount].touchCount = 0;
      m_zones[m_zoneCount].m1Hits = 0;
      m_zones[m_zoneCount].m5Hits = 0;
      m_zones[m_zoneCount].m15Hits = 0;
      m_zones[m_zoneCount].crashCount = 0;
      m_zones[m_zoneCount].score = 0;
      m_zones[m_zoneCount].active = true;
      m_zones[m_zoneCount].invalidatedTime = 0;
      m_zoneCount++;
   }
}

//+------------------------------------------------------------------+
//| Compute metrics for each zone                                     |
//+------------------------------------------------------------------+
void CResistanceEngine::ComputeZoneMetrics()
{
   for (int i = 0; i < m_zoneCount; i++)
   {
      m_zones[i].touchCount = CountTouches(i);
      m_zones[i].m1Hits = CountTimeframeHits(i, PERIOD_M1);
      m_zones[i].m5Hits = CountTimeframeHits(i, PERIOD_M5);
      m_zones[i].m15Hits = CountTimeframeHits(i, PERIOD_M15);
      m_zones[i].crashCount = CountZoneCrashes(i);
      m_zones[i].score = CalculateScore(m_zones[i]);

      if (m_zones[i].score < m_minScore)
         m_zones[i].active = false;
   }
}

//+------------------------------------------------------------------+
//| Count M1 touches for a zone                                       |
//+------------------------------------------------------------------+
int CResistanceEngine::CountTouches(int zoneIdx)
{
   int count = 0;
   double highBuffer[];
   ArraySetAsSeries(highBuffer, true);

   int copied = CopyHigh(m_symbol, PERIOD_M1, 0, m_barsM1, highBuffer);
   if (copied < 10) return 0;

   double zLow = m_zones[zoneIdx].low;
   double zHigh = m_zones[zoneIdx].high;

   for (int i = 0; i < copied; i++)
   {
      if (highBuffer[i] >= zLow && highBuffer[i] <= zHigh)
         count++;
   }

   return count;
}

//+------------------------------------------------------------------+
//| Count swing highs of given timeframe within zone                  |
//+------------------------------------------------------------------+
int CResistanceEngine::CountTimeframeHits(int zoneIdx, ENUM_TIMEFRAMES tf)
{
   int count = 0;
   double zLow = m_zones[zoneIdx].low;
   double zHigh = m_zones[zoneIdx].high;

   for (int i = 0; i < m_swingHighCount; i++)
   {
      if (m_swingHighs[i].timeframe == tf &&
          m_swingHighs[i].price >= zLow &&
          m_swingHighs[i].price <= zHigh)
      {
         count++;
      }
   }

   return count;
}

//+------------------------------------------------------------------+
//| Detect crash candles on M1                                        |
//+------------------------------------------------------------------+
void CResistanceEngine::DetectCrashes()
{
   m_crashCount = 0;
   double highBuffer[], lowBuffer[], closeBuffer[];
   ArraySetAsSeries(highBuffer, true);
   ArraySetAsSeries(lowBuffer, true);
   ArraySetAsSeries(closeBuffer, true);

   int hCopied = CopyHigh(m_symbol, PERIOD_M1, 0, m_barsM1, highBuffer);
   int lCopied = CopyLow(m_symbol, PERIOD_M1, 0, m_barsM1, lowBuffer);
   int cCopied = CopyClose(m_symbol, PERIOD_M1, 0, m_barsM1, closeBuffer);

   if (hCopied < 10 || lCopied < 10 || cCopied < 10) return;

   int total = MathMin(MathMin(hCopied, lCopied), cCopied);
   int crashSize = ArraySize(m_crashes);

   for (int i = 1; i < total; i++)
   {
      double range = highBuffer[i] - lowBuffer[i];
      if (range < m_crashMinRange) continue;

      double lowToClose = MathAbs(closeBuffer[i] - lowBuffer[i]);
      if (lowToClose <= range * m_crashClosePct)
      {
         if (m_crashCount >= crashSize)
         {
            crashSize += 50;
            ArrayResize(m_crashes, crashSize);
         }

         m_crashes[m_crashCount].price = highBuffer[i];
         m_crashes[m_crashCount].barIndex = i;
         m_crashes[m_crashCount].time = iTime(m_symbol, PERIOD_M1, i);
         m_crashCount++;
      }
   }
}

//+------------------------------------------------------------------+
//| Count crash candles within a zone                                 |
//+------------------------------------------------------------------+
int CResistanceEngine::CountZoneCrashes(int zoneIdx)
{
   if (m_crashCount == 0) return 0;

   int count = 0;
   double zLow = m_zones[zoneIdx].low;
   double zHigh = m_zones[zoneIdx].high;

   double highBuffer[], lowBuffer[], closeBuffer[];
   ArraySetAsSeries(highBuffer, true);
   ArraySetAsSeries(lowBuffer, true);
   ArraySetAsSeries(closeBuffer, true);

   int hCopied = CopyHigh(m_symbol, PERIOD_M1, 0, m_barsM1, highBuffer);
   int lCopied = CopyLow(m_symbol, PERIOD_M1, 0, m_barsM1, lowBuffer);
   int cCopied = CopyClose(m_symbol, PERIOD_M1, 0, m_barsM1, closeBuffer);

   if (hCopied < 10 || lCopied < 10 || cCopied < 10) return 0;

   int total = MathMin(MathMin(hCopied, lCopied), cCopied);

   for (int i = 1; i < total; i++)
   {
      double range = highBuffer[i] - lowBuffer[i];
      if (range < m_crashMinRange) continue;

      double lowToClose = MathAbs(closeBuffer[i] - lowBuffer[i]);
      if (lowToClose > range * m_crashClosePct) continue;

      if (highBuffer[i] >= zLow && lowBuffer[i] <= zHigh)
         count++;
   }

   return count;
}

//+------------------------------------------------------------------+
//| Calculate zone score                                              |
//+------------------------------------------------------------------+
int CResistanceEngine::CalculateScore(const ResistanceZone &zone)
{
   return zone.touchCount * 2 +
          zone.m5Hits * 10 +
          zone.m15Hits * 20 +
          zone.crashCount * 5;
}

//+------------------------------------------------------------------+
//| Get zone by index                                                 |
//+------------------------------------------------------------------+
bool CResistanceEngine::GetZone(int index, ResistanceZone &zone)
{
   if (index < 0 || index >= m_zoneCount) return false;
   zone = m_zones[index];
   return true;
}

//+------------------------------------------------------------------+
//| Find zone index containing a given price                          |
//+------------------------------------------------------------------+
int CResistanceEngine::FindZoneForPrice(double price)
{
   for (int i = 0; i < m_zoneCount; i++)
   {
      if (m_zones[i].active &&
          price >= m_zones[i].low &&
          price <= m_zones[i].high)
      {
         return i;
      }
   }
   return -1;
}

//+------------------------------------------------------------------+
//| Invalidate a specific zone                                        |
//+------------------------------------------------------------------+
void CResistanceEngine::InvalidateZone(int index)
{
   if (index >= 0 && index < m_zoneCount)
   {
      m_zones[index].active = false;
      m_zones[index].invalidatedTime = TimeCurrent();
      Print("ResistanceEngine: Zone #", index, " invalidated (center: ",
            DoubleToString(m_zones[index].center, _Digits), ")");
   }
}

//+------------------------------------------------------------------+
//| Invalidate all zones                                              |
//+------------------------------------------------------------------+
void CResistanceEngine::InvalidateAll()
{
   for (int i = 0; i < m_zoneCount; i++)
   {
      m_zones[i].active = false;
      m_zones[i].invalidatedTime = TimeCurrent();
   }
   Print("ResistanceEngine: All zones invalidated");
}

//+------------------------------------------------------------------+
//| Check if a crash occurred in the last N M1 candles                |
//+------------------------------------------------------------------+
bool CResistanceEngine::IsCrashRecent(int lookbackBars)
{
   datetime currentTime = iTime(m_symbol, PERIOD_M1, 0);

   for (int i = 0; i < m_crashCount; i++)
   {
      datetime barTime = m_crashes[i].time;

      for (int b = 1; b <= lookbackBars; b++)
      {
         datetime checkTime = iTime(m_symbol, PERIOD_M1, b);
         if (checkTime == 0) continue;

         if (barTime == checkTime)
            return true;
      }
   }

   return false;
}
//+------------------------------------------------------------------+
