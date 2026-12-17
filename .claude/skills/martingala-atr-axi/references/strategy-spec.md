# Especificación de la estrategia (v1.1, cerrada)

Estado: aprobada por el usuario. Los valores de partida (RSI 35, 3 x ATR, TP 10% ATR, progresión de lotes)
salen del paquete de Hobbiecode (origen del vídeo): son **hipótesis** de otro activo (Nasdaq 100, apalancamiento 1:20,
riesgo definido como % de cuenta), no resultados nuestros. Se optimizan dentro de los rangos de abajo.
Cualquier cambio de esta especificación se pregunta al usuario.

Nota sobre los multiplicadores: 1,75^2 = 3,06 y 1,75^3 = 5,36, así que la progresión de referencia es
×1,75 (no ×1,5, error de la primera versión). Redondeada a lotes enteros con base 0,01 da 0,01 / 0,02 / 0,03 / 0,05,
que es nuestra secuencia.

## Decisiones cerradas
| Elemento | Decisión |
|---|---|
| RSI / ATR | periodo 14 de partida (no se optimiza en v1) |
| Temporalidad de entrada | H1 base; variantes M30 y M15. Nunca por debajo de M15 |
| Temporalidad del ATR | la misma de entrada; variante con una temporalidad superior |
| ATR en la cesta | **congelado** al abrir la cesta (ATR0) |
| Dirección | un solo sentido a la vez por robot (sin cestas opuestas simultáneas) |
| Niveles | 4. Secuencia de lotes base 0,01 / 0,02 / 0,03 / 0,05; variante 0,01 / 0,01 / 0,02 / 0,03 |
| Intervalo entre entradas | variante: mínimo de velas de entrada entre un nivel y el siguiente (`InpMinBarsBetween`, 0 = sin mínimo) |
| RSI y ATR | **calculados a mano** (Wilder) sobre las últimas 500 velas cerradas, no con `iRSI`/`iATR`, para que MT5 y MT4 den el mismo valor |
| TP | precio medio de la cesta +/- tp_pct x ATR0, recalculado al añadir cada nivel |
| Stop | en precio: último nivel -/+ stop_n x ATR0 |
| Tope por robot | no se abre la cesta si la pérdida máxima calculada (con spread y comisión) supera `max_basket_loss_usd` (55-80 USD, se empieza en 80) |
| Tras un stop | pausa de 24 h (parámetro) |
| Filtros v1 | spread máximo = 2 x spread típico (de costs.md); sin nuevas cestas en el rollover. Noticias y fin de semana quedan como variantes posteriores |

## Definición exacta de los indicadores
Velas cerradas, la más antigua primero, 500 velas (`HISTORY`):
- **RSI(14):** semilla = media simple de los primeros 14 cambios al alza y a la baja; después suavizado de Wilder
  (`media = (media x 13 + nuevo) / 14`). RSI = 100 si la media a la baja es 0.
- **ATR(14):** rango verdadero = máx(alto−bajo, |alto−cierre previo|, |bajo−cierre previo|); semilla = media simple de los
  primeros 14; después Wilder.
- Referencia en Python: `scripts/indicadores_referencia.py` (coincide con Wilder estándar de pandas tras 500 velas).

## Lógica (pseudocódigo, base de MT5 y MT4)
```
Al abrir cada barra de la temporalidad de entrada (usando valores de barras CERRADAS):
  si no hay cesta, no hay pausa activa y los filtros pasan:
      si RSI(14)[1] <= rsi_entrada      -> abrir cesta COMPRA
      si RSI(14)[1] >= 100 - rsi_entrada -> abrir cesta VENTA
  al abrir la cesta: ATR0 = ATR(14)[1]; nivel_k = entrada -/+ k * dist_atr * ATR0 (k=1..3)
  comprobar tope: perdida_maxima(lotes, niveles, stop) <= max_basket_loss_usd, si no, no abrir

En cada tick con cesta abierta:
  si el precio alcanza nivel_k y k < 4: abrir lote[k]
  tras cada apertura: TP_cesta = precio_medio +/- tp_pct * ATR0; mismo TP y mismo SL en todas las posiciones
  SL_cesta = nivel_ultimo -/+ stop_n * ATR0 (puesto en el servidor, en todas las posiciones)
  si se alcanza TP o SL: cesta cerrada; si fue SL, pausa de 24 h
```
Compra: niveles por debajo de la entrada. Venta: simétrico. Las posiciones llevan TP y SL
en el servidor para que la cesta se cierre aunque el EA no esté en ejecución.

## Rangos de búsqueda (hipótesis; ~1.600 combinaciones por par)
| Parámetro | Valores |
|---|---|
| rsi_entrada | 30, 35, 40 |
| dist_atr | 2, 2,5, 3, 3,5, 4 |
| tp_pct | 5%, 10%, 15%, 20% |
| stop_n | 1, 1,5, 2 |
| secuencia de lotes | 2-3 opciones (arriba) |
| intervalo entre entradas | 0 y 1-2 velas (variante) |
| temporalidad | H1, M30, M15 |

## Pares
Propuestos por el usuario: **EURUSD, AUDCAD, USDJPY** (candidatos, no conclusión).
- EURUSD y USDJPY comparten el USD: se mide la correlación de sus curvas de equity.
- USDJPY tuvo una tendencia fuerte en 2022 (dentro del periodo IS): puede ser la prueba más dura.
- Reserva si alguno falla: EURGBP, AUDNZD.
- La elección final de los 3 robots la decide `scripts/portfolio_analysis.py`, no la intuición.

## Datos y periodos
- **IS (entrenamiento y optimización): 2021-01-01 a 2024-12-31**, partido en dos mitades para medir robustez:
  **mitad 1: 2021-01-01 a 2022-12-31; mitad 2: 2023-01-01 a 2024-12-31** (`InpCut = 2023.01.01`).
- **OOS (prueba): 2025-01-01 a 2026-11-30.** Se usa una sola vez al final, con la configuración ya elegida.
  Si el resultado obliga a tocar parámetros, el OOS queda quemado y hay que avisar al usuario.
- Los ticks reales de Axi son escasos y de calidad dudosa: se usan datos externos importados
  a MT5 como símbolos personalizados.
  - Dukascopy M1 (modelo de ticks generado a partir de M1) o Darwinex a tick desde 2021.
  - Comprobar antes: zona horaria y cambio de hora del servidor, huecos, y que las velas
    H1/M30/M15 coincidan con las de Axi.
  - Con un par, ejecutar la misma configuración con M1 y con ticks. Si difieren mucho, mandan los ticks.
- Costes: spread, comisión y swap de la cuenta real (Centinela / AlgoTap) aplicados al
  símbolo personalizado, no los del proveedor de datos. Prueba de estrés con spread +50%.
- 2021-2024 no incluye 2015 (SNB), 2016 (Brexit) ni 2020 (covid). Si Dukascopy M1 lo permite, ejecutar
  esos periodos **solo como estrés**, sin ajustar parámetros con ellos. Además, test de salto
  sintético: precio contra la cesta en N x ATR, para comprobar el peor caso.

## Selección de configuraciones (`scripts/analizar_barrido.py`)
- Solo cuenta la que **gana en las dos mitades**, con >= 20 operaciones y factor de beneficio >= 1,2 en cada una.
- Nota propia = mínimo de las dos mitades de (rentabilidad anual % / peor caída %).
- **Estabilidad:** al menos el 75% de las vecinas (un paso en un parámetro, el resto igual) también cumplen.
- Nota final = 0,5 x propia + 0,5 x media de las vecinas. Si ninguna es estable, no se elige ninguna.
- Sesgo de selección: la mejor de ~1.600 tiene parte de suerte; mitades y vecinas lo reducen, no lo eliminan.
- Antes de repetir una optimización idéntica, borrar la caché del Probador (si no, MT5 devuelve resultados guardados
  sin ejecutar el EA): `lanzar_tester.py --borrar-cache --datos <carpeta de datos>`.

## Puertas de aceptación
Las cifras de riesgo salen de `risk-profile.md`. Además (propuestas, el usuario decide):
- TP del nivel 1 >= 3 x (spread + comisión).
- Mínimo de ~100 cestas cerradas en el IS para que el resultado signifique algo.
- Se elige una zona estable de parámetros (vecinos con resultados parecidos), no el mejor punto aislado.
- Pérdida flotante máxima y peor stop dentro de los topes en IS y en OOS.

## Requisitos del EA
- Lee del símbolo lote mínimo, paso y dígitos; nunca valores fijos.
- Magic Number distinto por robot.
- Volcado a CSV `time,balance,equity` cada 5 minutos y cada nuevo mínimo de equity.
- MT5 en hedging (confirmado). Cada posición lleva su SL/TP.
- Cálculo de la pérdida máxima con la misma fórmula en MQL5 y MQL4 (ver `mt4-parity.md`).
