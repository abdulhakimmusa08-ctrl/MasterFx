//+------------------------------------------------------------------+
//|                        masterfx EA Pro                           |
//|                                                                  |
//+------------------------------------------------------------------+
#property strict
#property version   "1.01"

#include <Trade/Trade.mqh>

CTrade trade;

//=====================================================
// Inputs
//=====================================================
input int    StopLossPips       = 5;
input int    TakeProfitPips     = 10;
input double MaxSpreadPips      = 1.5;
input int    SwingStrength      = 3;
input int    MagicNumber        = 20260706;

input double RiskPercent        = 1.0;
input bool   AutoLot            = true;
input int    StopLoss           = 150;   // Fallback stop-loss points
input int    TakeProfit         = 250;   // Fallback take-profit points

input bool   UseTrailingStop    = true;
input bool   UseBreakEven       = true;

input int    MaxMitigations      = 1;
input int    LookBackCandles     = 50;
input double MinImpulsePips      = 15.0;

//=====================================================
// Internal settings
//=====================================================
double LastSwingHigh = 0.0;
double LastSwingLow  = 0.0;

datetime LastSwingHighTime = 0;
datetime LastSwingLowTime  = 0;

double PreviousSwingHigh = 0.0;
double PreviousSwingLow  = 0.0;

string MarketStructure = "UNKNOWN";

bool IsHH = false;
bool IsHL = false;
bool IsLH = false;
bool IsLL = false;

//=====================================================
// CHOCH Variables
//=====================================================
bool   BullishCHOCH = false;
bool   BearishCHOCH = false;
double CHOCHLevel   = 0.0;

//=====================================================
// BOS Variables
//=====================================================
bool     BullishBOS = false;
bool     BearishBOS = false;
double   BOSLevel   = 0.0;
datetime BOS_Time   = 0;

//=====================================================
// Order Block Variables
//=====================================================
double BullishOB_High = 0.0;
double BullishOB_Low  = 0.0;

double BearishOB_High = 0.0;
double BearishOB_Low  = 0.0;

bool BullishOBFound = false;
bool BearishOBFound = false;

int BullishOBMitigations = 0;
int BearishOBMitigations = 0;

//=====================================================
// Utility: pip size
//=====================================================
double PipSize()
{
   if(_Digits == 3 || _Digits == 5)
      return(_Point * 10.0);

   return(_Point);
}

//=====================================================
// Utility: normalize price
//=====================================================
double NormalizePrice(const double price)
{
   return(NormalizeDouble(price, _Digits));
}

//=====================================================
// Utility: normalize volume
//=====================================================
double NormalizeVolume(double volume)
{
   double minVolume  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double maxVolume  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double volumeStep = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);

   if(volumeStep <= 0.0)
      volumeStep = minVolume;

   if(volume < minVolume)
      volume = minVolume;

   if(volume > maxVolume)
      volume = maxVolume;

   volume = MathFloor(volume / volumeStep) * volumeStep;

   if(volume < minVolume)
      volume = minVolume;

   int volumeDigits = 2;

   if(volumeStep >= 1.0)
      volumeDigits = 0;
   else if(volumeStep >= 0.1)
      volumeDigits = 1;
   else if(volumeStep >= 0.01)
      volumeDigits = 2;
   else
      volumeDigits = 3;

   return(NormalizeDouble(volume, volumeDigits));
}

//=====================================================
// Dynamic Lot Size
//=====================================================
double GetLotSize()
{
   double balance = AccountInfoDouble(ACCOUNT_BALANCE);

   if(!AutoLot)
      return(NormalizeVolume(SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN)));

   if(balance >= 10.0 && balance < 100.0)
      return(NormalizeVolume(0.01));

   if(balance >= 100.0 && balance < 200.0)
      return(NormalizeVolume(0.02));

   if(balance >= 200.0 && balance < 500.0)
      return(NormalizeVolume(0.03));

   if(balance >= 500.0 && balance < 1000.0)
      return(NormalizeVolume(0.05));

   if(balance >= 1000.0)
   {
      double riskAmount = balance * RiskPercent / 100.0;

      // Conservative fallback calculation based on the original EA.
      double lot = riskAmount / 50.0;

      return(NormalizeVolume(lot));
   }

   return(NormalizeVolume(0.01));
}

//=====================================================
// Maximum Trades
//=====================================================
int GetMaxTrades()
{
   double balance = AccountInfoDouble(ACCOUNT_BALANCE);

   if(balance >= 10.0 && balance < 50.0)
      return(5);

   if(balance >= 50.0)
      return(10);

   return(5);
}

//=====================================================
// Count Current Positions
// Only count this EA's positions on this symbol.
//=====================================================
int CountOpenPositions()
{
   int count = 0;

   for(int i = 0; i < PositionsTotal(); i++)
   {
      ulong ticket = PositionGetTicket(i);

      if(ticket == 0)
         continue;

      if(!PositionSelectByTicket(ticket))
         continue;

      string symbol = PositionGetString(POSITION_SYMBOL);
      long magic    = PositionGetInteger(POSITION_MAGIC);

      if(symbol == _Symbol && magic == MagicNumber)
         count++;
   }

   return(count);
}

//=====================================================
// Initialization
//=====================================================
int OnInit()
{
   trade.SetExpertMagicNumber((ulong)MagicNumber);
   trade.SetTypeFillingBySymbol(_Symbol);

   Print("masterfx EA Pro Started");
   Print("Magic Number: ", MagicNumber);

   return(INIT_SUCCEEDED);
}

//=====================================================
// Main Tick
//=====================================================
void OnTick()
{
   int requiredBars = MathMax(100, LookBackCandles + SwingStrength + 10);

   if(Bars(_Symbol, _Period) < requiredBars)
      return;

   PreviousSwingHigh = LastSwingHigh;
   PreviousSwingLow  = LastSwingLow;

   LastSwingHigh = DetectSwingHigh();
   LastSwingLow  = DetectSwingLow();

   DetectMarketStructure();
   DetectCHOCH();
   DetectBOS();

   DetectBullishOB();
   DetectBearishOB();

   CheckBullishMitigation();
   CheckBearishMitigation();

   if(BullishOBFound &&
      BullishOBMitigations <= MaxMitigations)
   {
      Print("Valid Bullish Order Block Found");
   }

   if(BearishOBFound &&
      BearishOBMitigations <= MaxMitigations)
   {
      Print("Valid Bearish Order Block Found");
   }

   if(BullishCHOCH)
      Print("Bullish CHOCH Detected");

   if(BearishCHOCH)
      Print("Bearish CHOCH Detected");

   CheckEntry();
   ManageTrade();
}

//=====================================================
// Spread Filter
//=====================================================
double GetSpreadPips()
{
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);

   if(ask <= 0.0 || bid <= 0.0)
      return(DBL_MAX);

   return((ask - bid) / PipSize());
}

//=====================================================
bool SpreadIsAcceptable()
{
   return(GetSpreadPips() <= MaxSpreadPips);
}

//=====================================================
// Detect Swing High
//=====================================================
double DetectSwingHigh()
{
   int strength = MathMax(1, SwingStrength);
   int barsAvailable = Bars(_Symbol, _Period);

   if(barsAvailable < strength * 2 + 5)
      return(0.0);

   int maxIndex = MathMin(100, barsAvailable - strength - 1);

   for(int i = strength + 1; i <= maxIndex; i++)
   {
      bool swing = true;
      double centerHigh = iHigh(_Symbol, _Period, i);

      if(centerHigh <= 0.0)
         continue;

      for(int j = 1; j <= strength; j++)
      {
         double olderHigh = iHigh(_Symbol, _Period, i + j);
         double newerHigh = iHigh(_Symbol, _Period, i - j);

         if(centerHigh <= olderHigh || centerHigh <= newerHigh)
         {
            swing = false;
            break;
         }
      }

      if(swing)
      {
         LastSwingHighTime = iTime(_Symbol, _Period, i);
         return(centerHigh);
      }
   }

   return(0.0);
}

//=====================================================
// Detect Swing Low
//=====================================================
double DetectSwingLow()
{
   int strength = MathMax(1, SwingStrength);
   int barsAvailable = Bars(_Symbol, _Period);

   if(barsAvailable < strength * 2 + 5)
      return(0.0);

   int maxIndex = MathMin(100, barsAvailable - strength - 1);

   for(int i = strength + 1; i <= maxIndex; i++)
   {
      bool swing = true;
      double centerLow = iLow(_Symbol, _Period, i);

      if(centerLow <= 0.0)
         continue;

      for(int j = 1; j <= strength; j++)
      {
         double olderLow = iLow(_Symbol, _Period, i + j);
         double newerLow = iLow(_Symbol, _Period, i - j);

         if(centerLow >= olderLow || centerLow >= newerLow)
         {
            swing = false;
            break;
         }
      }

      if(swing)
      {
         LastSwingLowTime = iTime(_Symbol, _Period, i);
         return(centerLow);
      }
   }

   return(0.0);
}

//=====================================================
// Detect Market Structure
//=====================================================
void DetectMarketStructure()
{
   IsHH = false;
   IsHL = false;
   IsLH = false;
   IsLL = false;

   if(PreviousSwingHigh <= 0.0 ||
      PreviousSwingLow <= 0.0 ||
      LastSwingHigh <= 0.0 ||
      LastSwingLow <= 0.0)
   {
      return;
   }

   if(LastSwingHigh > PreviousSwingHigh)
      IsHH = true;

   if(LastSwingHigh < PreviousSwingHigh)
      IsLH = true;

   if(LastSwingLow > PreviousSwingLow)
      IsHL = true;

   if(LastSwingLow < PreviousSwingLow)
      IsLL = true;

   if(IsHH && IsHL)
      MarketStructure = "BULLISH";
   else if(IsLH && IsLL)
      MarketStructure = "BEARISH";
}

//=====================================================
// Detect Change Of Character
//=====================================================
void DetectCHOCH()
{
   BullishCHOCH = false;
   BearishCHOCH = false;

   double currentBid = SymbolInfoDouble(_Symbol, SYMBOL_BID);

   if(currentBid <= 0.0)
      return;

   if(MarketStructure == "BULLISH")
   {
      if(currentBid < LastSwingLow)
      {
         BearishCHOCH = true;
         CHOCHLevel = LastSwingLow;
      }
   }

   if(MarketStructure == "BEARISH")
   {
      if(currentBid > LastSwingHigh)
      {
         BullishCHOCH = true;
         CHOCHLevel = LastSwingHigh;
      }
   }
}

//=====================================================
// Detect Break Of Structure
//=====================================================
void DetectBOS()
{
   BullishBOS = false;
   BearishBOS = false;

   double closePrice = iClose(_Symbol, _Period, 1);

   if(closePrice <= 0.0)
      return;

   // Use the original MinImpulsePips input as the BOS displacement filter.
   double displacementRequired = MinImpulsePips * PipSize();

   if(MarketStructure == "BULLISH" &&
      LastSwingHigh > 0.0 &&
      closePrice > LastSwingHigh)
   {
      double displacement = closePrice - LastSwingHigh;

      if(displacement >= displacementRequired)
      {
         BullishBOS = true;
         BOSLevel = LastSwingHigh;
         BOS_Time = iTime(_Symbol, _Period, 1);
      }
   }

   if(MarketStructure == "BEARISH" &&
      LastSwingLow > 0.0 &&
      closePrice < LastSwingLow)
   {
      double displacement = LastSwingLow - closePrice;

      if(displacement >= displacementRequired)
      {
         BearishBOS = true;
         BOSLevel = LastSwingLow;
         BOS_Time = iTime(_Symbol, _Period, 1);
      }
   }
}

//=====================================================
// Detect Bullish Order Block
//=====================================================
void DetectBullishOB()
{
   BullishOBFound = false;

   if(!BullishBOS)
      return;

   int barsAvailable = Bars(_Symbol, _Period);
   int maxLookback = MathMin(LookBackCandles, barsAvailable - 1);

   for(int i = 2; i <= maxLookback; i++)
   {
      double candleOpen  = iOpen(_Symbol, _Period, i);
      double candleClose = iClose(_Symbol, _Period, i);

      bool bearishCandle = (candleClose < candleOpen);

      if(bearishCandle)
      {
         BullishOB_High = iHigh(_Symbol, _Period, i);
         BullishOB_Low  = iLow(_Symbol, _Period, i);

         BullishOBFound = true;
         break;
      }
   }
}

//=====================================================
// Detect Bearish Order Block
//=====================================================
void DetectBearishOB()
{
   BearishOBFound = false;

   if(!BearishBOS)
      return;

   int barsAvailable = Bars(_Symbol, _Period);
   int maxLookback = MathMin(LookBackCandles, barsAvailable - 1);

   for(int i = 2; i <= maxLookback; i++)
   {
      double candleOpen  = iOpen(_Symbol, _Period, i);
      double candleClose = iClose(_Symbol, _Period, i);

      bool bullishCandle = (candleClose > candleOpen);

      if(bullishCandle)
      {
         BearishOB_High = iHigh(_Symbol, _Period, i);
         BearishOB_Low  = iLow(_Symbol, _Period, i);

         BearishOBFound = true;
         break;
      }
   }
}

//=====================================================
// Count Bullish OB Mitigation
//=====================================================
void CheckBullishMitigation()
{
   BullishOBMitigations = 0;

   if(!BullishOBFound)
      return;

   int barsAvailable = Bars(_Symbol, _Period);
   int countBars = MathMin(50, barsAvailable - 1);

   for(int i = 0; i <= countBars; i++)
   {
      double low = iLow(_Symbol, _Period, i);

      if(low <= BullishOB_High &&
         low >= BullishOB_Low)
      {
         BullishOBMitigations++;
      }
   }
}

//=====================================================
// Count Bearish OB Mitigation
//=====================================================
void CheckBearishMitigation()
{
   BearishOBMitigations = 0;

   if(!BearishOBFound)
      return;

   int barsAvailable = Bars(_Symbol, _Period);
   int countBars = MathMin(50, barsAvailable - 1);

   for(int i = 0; i <= countBars; i++)
   {
      double high = iHigh(_Symbol, _Period, i);

      if(high >= BearishOB_Low &&
         high <= BearishOB_High)
      {
         BearishOBMitigations++;
      }
   }
}

//=====================================================
// Buy Setup
//=====================================================
bool BuySetup()
{
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);

   if(bid <= 0.0)
      return(false);

   if(MarketStructure != "BULLISH")
      return(false);

   if(!BullishBOS)
      return(false);

   if(!BullishOBFound)
      return(false);

   if(BullishOBMitigations > MaxMitigations)
      return(false);

   if(bid >= BullishOB_Low &&
      bid <= BullishOB_High)
   {
      return(true);
   }

   return(false);
}

//=====================================================
// Sell Setup
//=====================================================
bool SellSetup()
{
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);

   if(ask <= 0.0)
      return(false);

   if(MarketStructure != "BEARISH")
      return(false);

   if(!BearishBOS)
      return(false);

   if(!BearishOBFound)
      return(false);

   if(BearishOBMitigations > MaxMitigations)
      return(false);

   if(ask >= BearishOB_Low &&
      ask <= BearishOB_High)
   {
      return(true);
   }

   return(false);
}

//=====================================================
// Entry Function
//=====================================================
void CheckEntry()
{
   if(CountOpenPositions() >= GetMaxTrades())
      return;

   if(!SpreadIsAcceptable())
      return;

   double lot = GetLotSize();

   if(lot <= 0.0)
      return;

   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);

   if(ask <= 0.0 || bid <= 0.0)
      return;

   double pip = PipSize();

   // BUY
   if(BuySetup())
   {
      double sl = NormalizePrice(ask - StopLossPips * pip);
      double tp = NormalizePrice(ask + TakeProfitPips * pip);

      if(!trade.Buy(lot, _Symbol, 0.0, sl, tp, "SMC BUY"))
      {
         Print("BUY failed. Retcode: ",
               trade.ResultRetcode(),
               " - ",
               trade.ResultRetcodeDescription());
      }
   }

   // SELL
   if(SellSetup())
   {
      double sl = NormalizePrice(bid + StopLossPips * pip);
      double tp = NormalizePrice(bid - TakeProfitPips * pip);

      if(!trade.Sell(lot, _Symbol, 0.0, sl, tp, "SMC SELL"))
      {
         Print("SELL failed. Retcode: ",
               trade.ResultRetcode(),
               " - ",
               trade.ResultRetcodeDescription());
      }
   }
}

//=====================================================
// Trade Management
//=====================================================
void ManageTrade()
{
   if(!UseTrailingStop && !UseBreakEven)
      return;

   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);

   if(bid <= 0.0 || ask <= 0.0)
      return;

   double pip = PipSize();

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);

      if(ticket == 0)
         continue;

      if(!PositionSelectByTicket(ticket))
         continue;

      string symbol = PositionGetString(POSITION_SYMBOL);
      long magic    = PositionGetInteger(POSITION_MAGIC);

      if(symbol != _Symbol || magic != MagicNumber)
         continue;

      ENUM_POSITION_TYPE type =
         (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);

      double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
      double currentSL = PositionGetDouble(POSITION_SL);
      double currentTP = PositionGetDouble(POSITION_TP);

      double newSL = currentSL;

      // Break-even
      if(UseBreakEven)
      {
         if(type == POSITION_TYPE_BUY)
         {
            double profitDistance = bid - openPrice;

            if(profitDistance >= StopLossPips * pip)
            {
               double breakEvenSL = NormalizePrice(openPrice);

               if(currentSL == 0.0 || breakEvenSL > currentSL)
                  newSL = breakEvenSL;
            }
         }
         else if(type == POSITION_TYPE_SELL)
         {
            double profitDistance = openPrice - ask;

            if(profitDistance >= StopLossPips * pip)
            {
               double breakEvenSL = NormalizePrice(openPrice);

               if(currentSL == 0.0 || breakEvenSL < currentSL)
                  newSL = breakEvenSL;
            }
         }
      }

      // Trailing stop
      if(UseTrailingStop)
      {
         if(type == POSITION_TYPE_BUY)
         {
            double trailingSL =
               NormalizePrice(bid - StopLossPips * pip);

            if((newSL == 0.0 || trailingSL > newSL) &&
               trailingSL < bid)
            {
               newSL = trailingSL;
            }
         }
         else if(type == POSITION_TYPE_SELL)
         {
            double trailingSL =
               NormalizePrice(ask + StopLossPips * pip);

            if((newSL == 0.0 || trailingSL < newSL) &&
               trailingSL > ask)
            {
               newSL = trailingSL;
            }
         }
      }

      // Modify only if the SL actually needs improvement.
      bool shouldModify = false;

      if(type == POSITION_TYPE_BUY)
      {
         if(newSL > 0.0 &&
            (currentSL == 0.0 || newSL > currentSL + _Point))
         {
            shouldModify = true;
         }
      }
      else if(type == POSITION_TYPE_SELL)
      {
         if(newSL > 0.0 &&
            (currentSL == 0.0 || newSL < currentSL - _Point))
         {
            shouldModify = true;
         }
      }

      if(shouldModify)
      {
         if(!trade.PositionModify(ticket, newSL, currentTP))
         {
            Print("PositionModify failed for ticket ",
                  ticket,
                  ". Retcode: ",
                  trade.ResultRetcode(),
                  " - ",
                  trade.ResultRetcodeDescription());
         }
      }
   }
}

//=====================================================
// Deinitialization
//=====================================================
void OnDeinit(const int reason)
{
   Print("masterfx EA Pro stopped. Reason: ", reason);
}
//+------------------------------------------------------------------+
