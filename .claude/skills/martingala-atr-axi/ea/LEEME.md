# EA MartingalaATR (MT5) - estado: SIN COMPILAR NI PROBAR

Implementa `references/strategy-spec.md` v1. Se escribió sin acceso a MetaEditor.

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
- Hora de rollover: `InpRolloverFromHour/ToHour` es hora del servidor; comprobar en el broker cuándo es.
