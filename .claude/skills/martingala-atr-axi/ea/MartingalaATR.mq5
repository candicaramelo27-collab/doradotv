//+------------------------------------------------------------------+
//| MartingalaATR.mq5                                                 |
//| Implementa references/strategy-spec.md (v1). Cuenta HEDGING.      |
//| RSI y ATR calculados a mano (Wilder) para paridad exacta con MQL4. |
//| NO COMPILADO NI PROBADO TODAVIA: compilar en MetaEditor y revisar. |
//+------------------------------------------------------------------+
#property copyright "martingala-atr-axi"
#property version   "1.10"
#property description "Cesta de promediado por ATR (v1). Lotes enteros, ATR congelado."

#include <Trade/Trade.mqh>

#define LEVELS 4
#define HISTORY 500   // velas cerradas usadas para RSI y ATR

input group "Identidad"
input long            InpMagic               = 51001;

input group "Indicadores"
input int             InpRsiPeriod           = 14;
input int             InpAtrPeriod           = 14;
input ENUM_TIMEFRAMES InpAtrTf               = PERIOD_CURRENT; // PERIOD_CURRENT = la del grafico

input group "Entrada y niveles (hipotesis de partida)"
input double          InpRsiEntry            = 35.0;  // compras RSI<=x, ventas RSI>=100-x
input double          InpDistAtr             = 3.0;   // distancia entre niveles en ATR0
input double          InpTpPct               = 10.0;  // TP: % de ATR0 sobre el precio medio
input double          InpStopN               = 1.5;   // SL: N x ATR0 mas alla del ultimo nivel
input double          InpLot1                = 0.01;
input double          InpLot2                = 0.02;
input double          InpLot3                = 0.03;
input double          InpLot4                = 0.05;

input int             InpMinBarsBetween      = 0;     // velas de entrada minimas entre un nivel y el siguiente (0 = sin minimo)

input group "Riesgo"
input double          InpMaxBasketLossUsd    = 80.0;  // no abre si la perdida maxima calculada lo supera
input double          InpCommissionPerLotUsd = 0.0;   // comision ida y vuelta por lote (de costs.md)
input int             InpPauseHours          = 24;    // pausa tras un stop

input group "Filtros v1"
input int             InpMaxSpreadPoints     = 0;     // 0 = desactivado; sugerido 2 x spread tipico
input int             InpRolloverFromHour    = 23;    // hora del servidor; From = To desactiva
input int             InpRolloverToHour      = 1;

input group "Registro de equity (para portfolio_analysis.py)"
input bool            InpLogEquity           = true;
input int             InpLogSeconds          = 300;

input group "Robustez (solo Probador)"
input datetime        InpCut                 = 0;     // fecha que separa las dos mitades del IS (0 = sin mitades)

input group "Criterio de optimizacion"
input int             InpMinBaskets          = 100;   // minimo de cestas cerradas
input double          InpOptMaxDdUsd         = 0.0;   // 0 = sin tope; si se supera, criterio = 0

//--- estado
CTrade   trade;
ENUM_TIMEFRAMES g_atrTf = PERIOD_CURRENT;
double   g_lots[LEVELS];
datetime g_lastBar = 0, g_pauseUntil = 0, g_basketStart = 0;
int      g_prevN = 0, g_syncedN = 0;
double   g_atr0 = 0.0;
string   g_gvPrefix;
//--- estadisticas
int      g_opened = 0, g_tp = 0, g_sl = 0, g_other = 0, g_skipCap = 0;
int      g_levelHits[LEVELS + 1];
//--- log
int      g_fh = INVALID_HANDLE;
datetime g_lastLog = 0;
double   g_minEq = DBL_MAX;
//--- mitades del IS (Probador con InpCut)
int      g_half = 0;
double   h_peak[2], h_dd[2];
double   g_minEqAll = DBL_MAX;
int      g_frames = INVALID_HANDLE;

struct Basket
  {
   int                 n;
   ENUM_POSITION_TYPE  type;
   double              entry1;   // precio de apertura del primer nivel
   double              avg;      // precio medio ponderado
   double              lots;
   datetime            first;
   datetime            last;     // hora de la ultima entrada
   double              sl;       // SL del primer nivel
   double              tp;       // TP del primer nivel
  };

//+------------------------------------------------------------------+
double NormLot(const double lot)
  {
   double mn = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double mx = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double st = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(st <= 0.0) st = mn;
   double v = MathFloor(lot / st + 0.5) * st;
   v = MathMax(mn, MathMin(mx, v));
   return NormalizeDouble(v, 8);
  }

//--- RSI de Wilder sobre velas CERRADAS de la temporalidad tf (semilla: media simple de los primeros 'period' cambios)
bool CalcRsi(const ENUM_TIMEFRAMES tf, const int period, double &out)
  {
   MqlRates r[];
   int n = CopyRates(_Symbol, tf, 1, HISTORY, r);   // indice 0 = la mas antigua
   if(n < period * 3) return false;
   double gain = 0.0, loss = 0.0;
   for(int i = 1; i <= period; i++)
     {
      double d = r[i].close - r[i - 1].close;
      if(d > 0.0) gain += d; else loss -= d;
     }
   gain /= period; loss /= period;
   for(int i = period + 1; i < n; i++)
     {
      double d = r[i].close - r[i - 1].close;
      gain = (gain * (period - 1) + (d > 0.0 ? d : 0.0)) / period;
      loss = (loss * (period - 1) + (d < 0.0 ? -d : 0.0)) / period;
     }
   out = (loss == 0.0) ? 100.0 : 100.0 - 100.0 / (1.0 + gain / loss);
   return true;
  }

//--- ATR de Wilder sobre velas CERRADAS (semilla: media simple de los primeros 'period' rangos verdaderos)
bool CalcAtr(const ENUM_TIMEFRAMES tf, const int period, double &out)
  {
   MqlRates r[];
   int n = CopyRates(_Symbol, tf, 1, HISTORY, r);
   if(n < period * 3) return false;
   double atr = 0.0;
   for(int i = 1; i < n; i++)
     {
      double tr = MathMax(r[i].high - r[i].low,
                  MathMax(MathAbs(r[i].high - r[i - 1].close), MathAbs(r[i].low - r[i - 1].close)));
      if(i <= period) { atr += tr; if(i == period) atr /= period; }
      else atr = (atr * (period - 1) + tr) / period;
     }
   out = atr;
   return true;
  }

double SlDistance(const double atr0)  // distancia entrada1 -> SL
  {
   return ((LEVELS - 1) * InpDistAtr + InpStopN) * atr0;
  }

//--- aplica nivel minimo de stops del simbolo (avisa si cambia algo)
void ClampStops(const bool buy, double &sl, double &tp)
  {
   double dmin = MathMax((double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL),
                         (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_FREEZE_LEVEL)) * _Point;
   MqlTick tk;
   if(dmin <= 0.0 || !SymbolInfoTick(_Symbol, tk)) return;
   if(buy)
     {
      if(tp - tk.bid < dmin) { tp = tk.bid + dmin; Print("AVISO: TP ajustado al nivel minimo de stops"); }
      if(tk.bid - sl < dmin)   sl = tk.bid - dmin;
     }
   else
     {
      if(tk.ask - tp < dmin) { tp = tk.ask - dmin; Print("AVISO: TP ajustado al nivel minimo de stops"); }
      if(sl - tk.ask < dmin)   sl = tk.ask + dmin;
     }
  }

//--- perdida maxima si se llenan los 4 niveles y salta el SL (con comision)
double WorstCaseLoss(const bool buy, const double entry1, const double atr0)
  {
   double sl = buy ? entry1 - SlDistance(atr0) : entry1 + SlDistance(atr0);
   sl = NormalizeDouble(sl, _Digits);
   double total = 0.0;
   for(int k = 0; k < LEVELS; k++)
     {
      double ep = buy ? entry1 - k * InpDistAtr * atr0 : entry1 + k * InpDistAtr * atr0;
      ep = NormalizeDouble(ep, _Digits);
      double pr = 0.0;
      if(!OrderCalcProfit(buy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, _Symbol, g_lots[k], ep, sl, pr))
         return -1.0;
      total += -pr + g_lots[k] * InpCommissionPerLotUsd;
     }
   return total;
  }

//+------------------------------------------------------------------+
void ReadBasket(Basket &b)
  {
   b.n = 0; b.lots = 0.0; b.entry1 = 0.0; b.avg = 0.0; b.sl = 0.0; b.tp = 0.0;
   b.type = POSITION_TYPE_BUY; b.first = 0; b.last = 0;
   double sumpv = 0.0;
   long firstMsc = LONG_MAX, lastMsc = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      double v = PositionGetDouble(POSITION_VOLUME);
      double p = PositionGetDouble(POSITION_PRICE_OPEN);
      long   m = PositionGetInteger(POSITION_TIME_MSC);
      b.n++; b.lots += v; sumpv += v * p;
      if(m > lastMsc) lastMsc = m;
      if(m < firstMsc)
        {
         firstMsc = m;
         b.entry1 = p;
         b.type   = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
         b.sl     = PositionGetDouble(POSITION_SL);
         b.tp     = PositionGetDouble(POSITION_TP);
         b.first  = (datetime)(m / 1000);
        }
     }
   if(b.n > 0 && b.lots > 0.0) b.avg = sumpv / b.lots;
   b.last = (datetime)(lastMsc / 1000);
  }

//--- recupera ATR0: memoria, variable global o formula inversa desde el SL
void LoadAtr0(const Basket &b)
  {
   if(g_atr0 > 0.0) return;
   string name = g_gvPrefix + "ATR0";
   if(GlobalVariableCheck(name)) { g_atr0 = GlobalVariableGet(name); return; }
   double d = (LEVELS - 1) * InpDistAtr + InpStopN;
   if(b.sl > 0.0 && d > 0.0)
     {
      g_atr0 = MathAbs(b.entry1 - b.sl) / d;
      Print("AVISO: ATR0 recuperado desde el SL: ", DoubleToString(g_atr0, _Digits));
     }
  }

//--- deja SL y TP correctos en todas las posiciones de la cesta
bool UpdateSLTP(const Basket &b)
  {
   bool buy = (b.type == POSITION_TYPE_BUY);
   double sl = buy ? b.entry1 - SlDistance(g_atr0) : b.entry1 + SlDistance(g_atr0);
   double tp = buy ? b.avg + InpTpPct / 100.0 * g_atr0 : b.avg - InpTpPct / 100.0 * g_atr0;
   ClampStops(buy, sl, tp);
   sl = NormalizeDouble(sl, _Digits);
   tp = NormalizeDouble(tp, _Digits);
   bool ok = true;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      double csl = PositionGetDouble(POSITION_SL), ctp = PositionGetDouble(POSITION_TP);
      if(MathAbs(csl - sl) > _Point / 2.0 || MathAbs(ctp - tp) > _Point / 2.0)
         if(!trade.PositionModify(t, sl, tp))
           {
            Print("PositionModify fallo: ", trade.ResultRetcodeDescription());
            ok = false;
           }
     }
   return ok;
  }

//+------------------------------------------------------------------+
bool EntryAllowed()
  {
   if(TimeCurrent() < g_pauseUntil) return false;
   if(InpMaxSpreadPoints > 0 && SymbolInfoInteger(_Symbol, SYMBOL_SPREAD) > InpMaxSpreadPoints) return false;
   if(InpRolloverFromHour != InpRolloverToHour)
     {
      MqlDateTime dt;
      TimeToStruct(TimeCurrent(), dt);
      int h = dt.hour;
      if(InpRolloverFromHour < InpRolloverToHour)
        { if(h >= InpRolloverFromHour && h < InpRolloverToHour) return false; }
      else
        { if(h >= InpRolloverFromHour || h < InpRolloverToHour) return false; }
     }
   return true;
  }

void TryOpenBasket()
  {
   if(!EntryAllowed()) return;
   double rsi, atr;
   if(!CalcRsi(_Period, InpRsiPeriod, rsi) || !CalcAtr(g_atrTf, InpAtrPeriod, atr) || atr <= 0.0) return;
   bool buy;
   if(rsi <= InpRsiEntry)               buy = true;
   else if(rsi >= 100.0 - InpRsiEntry)  buy = false;
   else return;
   MqlTick tk;
   if(!SymbolInfoTick(_Symbol, tk)) return;
   double entry = buy ? tk.ask : tk.bid;
   double worst = WorstCaseLoss(buy, entry, atr);
   if(worst < 0.0) { Print("No se pudo calcular la perdida maxima (OrderCalcProfit)"); return; }
   if(worst > InpMaxBasketLossUsd) { g_skipCap++; return; }
   double sl = buy ? entry - SlDistance(atr) : entry + SlDistance(atr);
   double tp = buy ? entry + InpTpPct / 100.0 * atr : entry - InpTpPct / 100.0 * atr;
   ClampStops(buy, sl, tp);
   sl = NormalizeDouble(sl, _Digits);
   tp = NormalizeDouble(tp, _Digits);
   bool ok = buy ? trade.Buy(g_lots[0], _Symbol, 0.0, sl, tp, "MATR")
                 : trade.Sell(g_lots[0], _Symbol, 0.0, sl, tp, "MATR");
   if(ok)
     {
      g_atr0 = atr;
      GlobalVariableSet(g_gvPrefix + "ATR0", atr);
      g_opened++;
     }
   else Print("Apertura fallida: ", trade.ResultRetcodeDescription());
  }

void TryNextLevel(const Basket &b)
  {
   if(b.n >= LEVELS || g_atr0 <= 0.0) return;
   if(InpMinBarsBetween > 0 && iBarShift(_Symbol, _Period, b.last, false) < InpMinBarsBetween) return;
   bool buy = (b.type == POSITION_TYPE_BUY);
   double lvl = buy ? b.entry1 - b.n * InpDistAtr * g_atr0 : b.entry1 + b.n * InpDistAtr * g_atr0;
   MqlTick tk;
   if(!SymbolInfoTick(_Symbol, tk)) return;
   bool hit = buy ? (tk.ask <= lvl) : (tk.bid >= lvl);
   if(!hit) return;
   double sl = buy ? b.entry1 - SlDistance(g_atr0) : b.entry1 + SlDistance(g_atr0);
   double tp = b.tp;
   sl = NormalizeDouble(sl, _Digits);
   bool ok = buy ? trade.Buy(g_lots[b.n], _Symbol, 0.0, sl, tp, "MATR")
                 : trade.Sell(g_lots[b.n], _Symbol, 0.0, sl, tp, "MATR");
   if(!ok) Print("Nivel ", b.n + 1, " fallido: ", trade.ResultRetcodeDescription());
  }

//--- clasifica el cierre de la cesta; pausa solo tras SL
void OnBasketClosed()
  {
   bool sawSl = false, sawTp = false;
   if(HistorySelect(g_basketStart - 60, TimeCurrent() + 60))
     {
      for(int i = HistoryDealsTotal() - 1; i >= 0; i--)
        {
         ulong d = HistoryDealGetTicket(i);
         if(d == 0) continue;
         if(HistoryDealGetString(d, DEAL_SYMBOL) != _Symbol) continue;
         if(HistoryDealGetInteger(d, DEAL_MAGIC) != InpMagic) continue;
         if(HistoryDealGetInteger(d, DEAL_ENTRY) != DEAL_ENTRY_OUT) continue;
         long r = HistoryDealGetInteger(d, DEAL_REASON);
         if(r == DEAL_REASON_SL) sawSl = true;
         else if(r == DEAL_REASON_TP) sawTp = true;
        }
     }
   if(sawSl)
     {
      g_sl++;
      g_pauseUntil = TimeCurrent() + InpPauseHours * 3600;
     }
   else if(sawTp) g_tp++;
   else g_other++;   // cierre manual, Centinela u otro: se cuenta aparte
   g_atr0 = 0.0;
   GlobalVariableDel(g_gvPrefix + "ATR0");
  }

bool IsNewBar()
  {
   datetime t = iTime(_Symbol, _Period, 0);
   if(t == g_lastBar) return false;
   g_lastBar = t;
   return true;
  }

void LogEquity()
  {
   if(g_fh == INVALID_HANDLE) return;
   double eq = AccountInfoDouble(ACCOUNT_EQUITY);
   datetime now = TimeCurrent();
   bool newMin = (eq < g_minEq - 1.0);   // nuevo minimo con al menos 1 USD de diferencia
   if(newMin) g_minEq = eq;
   if(newMin || now - g_lastLog >= InpLogSeconds)
     {
      string ts = TimeToString(now, TIME_DATE | TIME_SECONDS);
      StringReplace(ts, ".", "-");
      FileWrite(g_fh, ts, DoubleToString(AccountInfoDouble(ACCOUNT_BALANCE), 2), DoubleToString(eq, 2));
      g_lastLog = now;
     }
  }

//--- peor caida de cada mitad del IS (la segunda empieza de cero en InpCut)
void TrackHalves()
  {
   double eq = AccountInfoDouble(ACCOUNT_EQUITY);
   int h = (InpCut > 0 && TimeCurrent() >= InpCut) ? 1 : 0;
   if(h != g_half) { g_half = h; h_peak[h] = eq; }
   if(eq > h_peak[g_half]) h_peak[g_half] = eq;
   double dd = h_peak[g_half] - eq;
   if(dd > h_dd[g_half]) h_dd[g_half] = dd;
   if(eq < g_minEqAll) g_minEqAll = eq;
  }

//+------------------------------------------------------------------+
int OnInit()
  {
   if((ENUM_ACCOUNT_MARGIN_MODE)AccountInfoInteger(ACCOUNT_MARGIN_MODE) != ACCOUNT_MARGIN_MODE_RETAIL_HEDGING)
     { Print("ERROR: la cuenta debe ser HEDGING."); return INIT_FAILED; }
   if(PeriodSeconds(_Period) < 900)
     { Print("ERROR: temporalidad minima M15."); return INIT_PARAMETERS_INCORRECT; }
   g_atrTf = (InpAtrTf == PERIOD_CURRENT) ? _Period : InpAtrTf;
   if(PeriodSeconds(g_atrTf) < PeriodSeconds(_Period))
     { Print("ERROR: la temporalidad del ATR no puede ser menor que la de entrada."); return INIT_PARAMETERS_INCORRECT; }

   double raw[LEVELS];
   raw[0] = InpLot1; raw[1] = InpLot2; raw[2] = InpLot3; raw[3] = InpLot4;
   for(int k = 0; k < LEVELS; k++)
     {
      g_lots[k] = NormLot(raw[k]);
      if(MathAbs(g_lots[k] - raw[k]) > 1e-9)
         Print("AVISO: lote nivel ", k + 1, " ajustado de ", raw[k], " a ", g_lots[k]);
     }

   trade.SetExpertMagicNumber(InpMagic);
   trade.SetDeviationInPoints(20);
   trade.SetTypeFillingBySymbol(_Symbol);

   g_gvPrefix = "MATR_" + IntegerToString(InpMagic) + "_" + _Symbol + "_";
   if(MQLInfoInteger(MQL_TESTER)) GlobalVariablesDeleteAll(g_gvPrefix);
   if(GlobalVariableCheck(g_gvPrefix + "PAUSE")) g_pauseUntil = (datetime)(long)GlobalVariableGet(g_gvPrefix + "PAUSE");

   if(InpLogEquity && !MQLInfoInteger(MQL_OPTIMIZATION))
     {
      string fn = "equity_" + _Symbol + "_" + IntegerToString(InpMagic) + ".csv";
      g_fh = FileOpen(fn, FILE_WRITE | FILE_CSV | FILE_ANSI | FILE_COMMON, ',');
      if(g_fh != INVALID_HANDLE) FileWrite(g_fh, "time", "balance", "equity");
      else Print("AVISO: no se pudo abrir ", fn);
     }
   ArrayInitialize(g_levelHits, 0);
   double eq0 = AccountInfoDouble(ACCOUNT_EQUITY);
   h_peak[0] = h_peak[1] = eq0; h_dd[0] = h_dd[1] = 0.0; g_half = 0; g_minEqAll = eq0;
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   if(g_pauseUntil > 0) GlobalVariableSet(g_gvPrefix + "PAUSE", (double)(long)g_pauseUntil);
   if(g_fh != INVALID_HANDLE) { FileClose(g_fh); g_fh = INVALID_HANDLE; }
   PrintFormat("RESUMEN %s magic=%I64d: abiertas=%d TP=%d SL=%d otros=%d rechazadas_por_tope=%d | niveles alcanzados: N1=%d N2=%d N3=%d N4=%d",
               _Symbol, InpMagic, g_opened, g_tp, g_sl, g_other, g_skipCap,
               g_levelHits[1], g_levelHits[2], g_levelHits[3], g_levelHits[4]);
  }

void OnTick()
  {
   TrackHalves();
   bool newBar = IsNewBar();
   Basket b;
   ReadBasket(b);
   if(b.n == 0)
     {
      if(g_prevN > 0) OnBasketClosed();
      g_prevN = 0; g_syncedN = 0;
      if(newBar) TryOpenBasket();
     }
   else
     {
      if(g_prevN == 0) g_basketStart = b.first;
      LoadAtr0(b);
      if(g_atr0 > 0.0)
        {
         if(b.n != g_syncedN && UpdateSLTP(b)) g_syncedN = b.n;
         TryNextLevel(b);
        }
      if(b.n > g_prevN && b.n <= LEVELS) g_levelHits[b.n]++;
      g_prevN = b.n;
     }
   LogEquity();
  }

//--- criterio para el optimizador: beneficio / drawdown de equity
double OnTester()
  {
   double profit = TesterStatistics(STAT_PROFIT);
   double dd     = TesterStatistics(STAT_EQUITY_DD);
   int baskets = g_tp + g_sl + g_other;
   double criterio = 0.0;
   if(baskets >= InpMinBaskets && profit > 0.0 && !(InpOptMaxDdUsd > 0.0 && dd > InpOptMaxDdUsd))
      criterio = profit / MathMax(dd, 1.0);

   if(InpCut > 0)   // cifras de cada mitad, para scripts/analizar_barrido.py
     {
      double win[2] = {0.0, 0.0}, los[2] = {0.0, 0.0};
      int ops[2] = {0, 0};
      HistorySelect(0, TimeCurrent() + 86400);
      for(int i = 0; i < HistoryDealsTotal(); i++)
        {
         ulong t = HistoryDealGetTicket(i);
         long tipo = HistoryDealGetInteger(t, DEAL_TYPE);
         if(tipo != DEAL_TYPE_BUY && tipo != DEAL_TYPE_SELL) continue;
         int h = ((datetime)HistoryDealGetInteger(t, DEAL_TIME) < InpCut) ? 0 : 1;
         double r = HistoryDealGetDouble(t, DEAL_PROFIT) + HistoryDealGetDouble(t, DEAL_SWAP)
                  + HistoryDealGetDouble(t, DEAL_COMMISSION);
         long e = HistoryDealGetInteger(t, DEAL_ENTRY);
         if(e == DEAL_ENTRY_OUT || e == DEAL_ENTRY_OUT_BY) ops[h]++;
         if(r > 0.0) win[h] += r; else los[h] -= r;
        }
      double d[12];
      d[0]  = TesterStatistics(STAT_INITIAL_DEPOSIT);
      d[1]  = win[0] - los[0];
      d[2]  = win[1] - los[1];
      d[3]  = ops[0];
      d[4]  = ops[1];
      d[5]  = los[0] > 0.0 ? win[0] / los[0] : (win[0] > 0.0 ? 99.0 : 0.0);
      d[6]  = los[1] > 0.0 ? win[1] / los[1] : (win[1] > 0.0 ? 99.0 : 0.0);
      d[7]  = h_dd[0];
      d[8]  = h_dd[1];
      d[9]  = MathMax(0.0, d[0] - g_minEqAll);   // peor perdida flotante desde el deposito
      d[10] = g_sl;
      d[11] = g_tp;
      FrameAdd("mh", 1, criterio, d);
     }
   return criterio;
  }

void OnTesterInit()
  {
   FolderCreate("MartingalaATR", FILE_COMMON);
   g_frames = FileOpen("MartingalaATR\\frames.csv", FILE_WRITE | FILE_CSV | FILE_ANSI | FILE_COMMON, ';');
   if(g_frames != INVALID_HANDLE)
      FileWrite(g_frames, "pasada", "deposito", "beneficio1", "beneficio2", "ops1", "ops2", "pf1", "pf2",
                "dd1", "dd2", "perdida_max", "sl", "tp", "parametros");
  }

void OnTesterPass()
  {
   ulong pasada; string nombre; long id; double valor; double d[];
   while(FrameNext(pasada, nombre, id, valor, d))
     {
      if(g_frames == INVALID_HANDLE || nombre != "mh" || ArraySize(d) < 12) continue;
      string params[]; uint n = 0; string txt = "";
      if(FrameInputs(pasada, params, n))
         for(uint k = 0; k < n; k++) txt += (k > 0 ? "|" : "") + params[k];
      FileWrite(g_frames, IntegerToString((long)pasada), DoubleToString(d[0], 2), DoubleToString(d[1], 2), DoubleToString(d[2], 2),
                DoubleToString(d[3], 0), DoubleToString(d[4], 0), DoubleToString(d[5], 3), DoubleToString(d[6], 3),
                DoubleToString(d[7], 2), DoubleToString(d[8], 2), DoubleToString(d[9], 2),
                DoubleToString(d[10], 0), DoubleToString(d[11], 0), txt);
     }
  }

void OnTesterDeinit()
  {
   OnTesterPass();
   if(g_frames != INVALID_HANDLE) { FileClose(g_frames); g_frames = INVALID_HANDLE; }
  }
//+------------------------------------------------------------------+
