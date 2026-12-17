# Paridad MT5 -> MT4

"Idéntico" no significa binario idéntico: las APIs de MQL4 y MQL5 difieren.
Aquí significa mismas operaciones sobre los mismos datos.

## Estructura
- La lógica se escribe una vez en la especificación (pseudocódigo) y se
  implementa en `.mq5` y `.mq4` con la misma estructura de funciones.
- Un `.set` solo lleva entradas. El EA de MT4 es otro ejecutable (`.ex4`).

## Comprobaciones previas
- RSI y ATR se calculan a mano en ambos EA (Wilder, 500 velas cerradas). Comparar el valor de cada plataforma sobre la
  misma barra con `scripts/indicadores_referencia.py` antes de dar nada por equivalente.
- Hora del servidor y cierre de velas (H1/M30/M15) iguales en ambas.
- Nombre, dígitos y tamaño de lote del símbolo.
- MT5 en hedging.
- El tester de MT4 no usa ticks reales: no se compara contra el backtest de MT5.

## Criterio de paridad
Mismo periodo en demo: el log de operaciones de ambos coincide en hora, dirección, precio de entrada (con tolerancia
por feed) y lote. Después, forward test con 0,01 lotes antes de usar la secuencia completa.
