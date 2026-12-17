# EA MartingalaATR (MT5) v1.1 - estado: SIN COMPILAR NI PROBAR

Implementa `references/strategy-spec.md` v1.1. Se escribió sin acceso a MetaEditor.
Incluye también `CrearSimboloPersonalizado.mq5` (script, tampoco compilado).

## Flujo de datos y backtest (en tu PC con MT5)
1. `python3 -I scripts/dukascopy_descargar.py EURUSD --desde 2021-01-01 --hasta 2026-11-30 --salida dk_EURUSD_M1.csv`
   (comprueba hora y decimales contra tu broker). Copia el CSV a `Common\Files`.
2. Ejecuta `CrearSimboloPersonalizado` (spread fijo = el de `costs.md`; swaps de tu broker).
3. `scripts/lanzar_tester.py` genera el `.ini`; el barrido escribe `Common\Files\MartingalaATR\frames.csv`.
4. `scripts/analizar_barrido.py` ordena por mitades y estabilidad.

## Compilar
1. Copiar `MartingalaATR.mq5` a `MQL5/Experts/` del terminal MT5 (Archivo > Abrir carpeta de datos).
2. Abrir en MetaEditor y compilar (F7). Pasar al asistente los errores o avisos literales.

## Primera comprobación (un par, un mes, modo visual)
- En el diario debe aparecer que la cuenta es hedging y los lotes 0,01 / 0,02 / 0,03 / 0,05 sin avisos de ajuste.
- Comprobar a mano en un caso: nivel 2 a 3 x ATR0 del primero; mismo SL en todas las posiciones; TP = precio medio + 10% ATR0.
- Revisar que el CSV `equity_<simbolo>_<magic>.csv` se crea en la carpeta comun (Archivo > Abrir carpeta comun de datos > Files).
- Al terminar, el diario imprime RESUMEN con cestas abiertas, TP, SL y niveles alcanzados.

## Comportamientos a conocer
- Si la cesta se cierra por algo distinto de TP o SL (por ejemplo Centinela), se cuenta como "otros" y NO activa la pausa de 24 h (la especificacion solo pausa tras SL). Decisión pendiente del usuario.
- El CSV registra cada 5 minutos y cuando el equity baja 1 USD por debajo del minimo anterior; el flotante maximo puede quedar hasta ~1 USD por encima del real.
- `OnTester` devuelve beneficio / drawdown de equity; da 0 si hay menos de `InpMinBaskets` cestas o si se supera `InpOptMaxDdUsd` (0 = sin tope).
- Con `InpCut` (fecha), `OnTester` añade al CSV de frames las cifras de cada mitad; sin `InpCut` no escribe nada.
- `InpMinBarsBetween` > 0 exige velas mínimas entre niveles (variante).
- Hora de rollover: `InpRolloverFromHour/ToHour` es hora del servidor; comprobar en el broker cuándo es.
