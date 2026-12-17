//+------------------------------------------------------------------+
//| CrearSimboloPersonalizado.mq5 (script)                            |
//| Crea un simbolo personalizado con velas M1 de un CSV (el que      |
//| genera scripts/dukascopy_descargar.py) copiando la especificacion |
//| (contrato, digitos, swaps) de un simbolo de tu broker.            |
//| NO COMPILADO NI PROBADO TODAVIA: compilar en MetaEditor.          |
//|                                                                   |
//| CSV: time,open,high,low,close,tick_volume  (time = AAAA.MM.DD HH:MM) |
//| El spread es FIJO (SpreadPuntos): usa el spread real de tu cuenta  |
//| (references/costs.md). Para el estres, repite con spread +50%.    |
//+------------------------------------------------------------------+
#property copyright "martingala-atr-axi"
#property version   "1.00"
#property script_show_inputs

input string Nombre         = "EURUSD_DK";         // simbolo nuevo
input string Origen         = "EURUSD";            // simbolo de tu broker del que se copia la especificacion
input string Fichero        = "dk_EURUSD_M1.csv";  // CSV de velas M1
input bool   CarpetaComun   = true;                // true: carpeta comun (Common\Files); false: MQL5\Files
input int    SpreadPuntos   = 0;                   // spread fijo en puntos
input int    VolumenMinimo  = 4;                   // tick_volume minimo por vela (ver nota abajo)
input bool   PonerSwaps     = false;               // sustituir los swaps copiados por los de abajo
input double SwapLargo      = 0.0;                 // swap de compras (en las unidades del broker)
input double SwapCorto      = 0.0;                 // swap de ventas
input bool   Sesion24h      = true;                // sesiones de cotizacion y trading de 24 h todos los dias
// Nota: con tick_volume muy bajo el Probador puede no generar los cuatro precios (O,H,L,C) de cada vela;
// 4 es un minimo prudente, pero conviene comprobar en un backtest visual que las velas se reproducen bien.

string Crear(long &total, datetime &primera, datetime &ultima)
  {
   total = 0; primera = 0; ultima = 0;
   if(!SymbolSelect(Origen, true))
      return "El simbolo " + Origen + " no existe en este broker.";
   if(SymbolInfoInteger(Nombre, SYMBOL_EXIST) && SymbolInfoInteger(Nombre, SYMBOL_CUSTOM))
     {
      SymbolSelect(Nombre, false);
      if(!CustomSymbolDelete(Nombre))
         return "No se pudo borrar el " + Nombre + " anterior (error " + IntegerToString(GetLastError()) +
                "). Quitalo de Observacion del mercado y de los graficos y repite.";
     }
   if(!CustomSymbolCreate(Nombre, "", Origen))
      return "No se pudo crear " + Nombre + " (error " + IntegerToString(GetLastError()) + ").";

   CustomSymbolSetInteger(Nombre, SYMBOL_SPREAD_FLOAT, false);
   CustomSymbolSetInteger(Nombre, SYMBOL_SPREAD, SpreadPuntos);
   CustomSymbolSetInteger(Nombre, SYMBOL_TRADE_STOPS_LEVEL, 0);
   CustomSymbolSetInteger(Nombre, SYMBOL_TRADE_FREEZE_LEVEL, 0);
   if(PonerSwaps)
     {
      CustomSymbolSetDouble(Nombre, SYMBOL_SWAP_LONG, SwapLargo);
      CustomSymbolSetDouble(Nombre, SYMBOL_SWAP_SHORT, SwapCorto);
     }
   if(Sesion24h)
      for(int d = 0; d < 7; d++)
        {
         CustomSymbolSetSessionQuote(Nombre, (ENUM_DAY_OF_WEEK)d, 0, 0, 86400);
         CustomSymbolSetSessionTrade(Nombre, (ENUM_DAY_OF_WEEK)d, 0, 0, 86400);
         for(int k = 1; k < 4; k++)
           {
            CustomSymbolSetSessionQuote(Nombre, (ENUM_DAY_OF_WEEK)d, k, 0, 0);
            CustomSymbolSetSessionTrade(Nombre, (ENUM_DAY_OF_WEEK)d, k, 0, 0);
           }
        }

   int flags = FILE_READ | FILE_CSV | FILE_ANSI | (CarpetaComun ? FILE_COMMON : 0);
   int h = FileOpen(Fichero, flags, ',');
   if(h == INVALID_HANDLE)
      return "No encuentro " + Fichero + " (error " + IntegerToString(GetLastError()) + ").";

   for(int c = 0; c < 6; c++) FileReadString(h);   // cabecera

   const int TROZO = 100000;
   MqlRates buf[];
   ArrayResize(buf, TROZO);
   int n = 0;
   string f[6];
   datetime anterior = 0;
   while(!FileIsEnding(h))
     {
      for(int c = 0; c < 6; c++) f[c] = FileReadString(h);
      if(StringLen(f[0]) < 16) continue;
      datetime t = StringToTime(f[0]);
      if(t <= anterior) continue;                   // orden estricto ascendente
      anterior = t;
      buf[n].time = t;
      buf[n].open = StringToDouble(f[1]);
      buf[n].high = StringToDouble(f[2]);
      buf[n].low = StringToDouble(f[3]);
      buf[n].close = StringToDouble(f[4]);
      buf[n].tick_volume = MathMax((long)VolumenMinimo, StringToInteger(f[5]));
      buf[n].real_volume = 0;
      buf[n].spread = SpreadPuntos;
      if(primera == 0) primera = t;
      ultima = t;
      n++;
      if(n == TROZO)
        {
         if(CustomRatesUpdate(Nombre, buf, n) < 0) Print(Nombre, ": error al cargar velas (", GetLastError(), ")");
         total += n; n = 0;
        }
     }
   if(n > 0)
     {
      ArrayResize(buf, n);
      if(CustomRatesUpdate(Nombre, buf, n) < 0) Print(Nombre, ": error al cargar velas (", GetLastError(), ")");
      total += n;
     }
   FileClose(h);
   SymbolSelect(Nombre, true);
   return "";
  }

void OnStart()
  {
   long total; datetime primera, ultima;
   string error = Crear(total, primera, ultima);
   string resumen = error;
   if(error == "")
      resumen = Nombre + ": " + IntegerToString(total) + " velas (" + TimeToString(primera, TIME_DATE | TIME_MINUTES) +
                " a " + TimeToString(ultima, TIME_DATE | TIME_MINUTES) + "), especificacion de " + Origen +
                ", spread fijo " + IntegerToString(SpreadPuntos) + " puntos, swaps " +
                DoubleToString(SymbolInfoDouble(Nombre, SYMBOL_SWAP_LONG), 2) + " / " +
                DoubleToString(SymbolInfoDouble(Nombre, SYMBOL_SWAP_SHORT), 2);
   Print(resumen);
   Alert(resumen);
  }
//+------------------------------------------------------------------+
