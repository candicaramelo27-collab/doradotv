# Especificación de la estrategia

Los valores de partida vienen de un vídeo cuyo origen no está verificado.
Son hipótesis, no reglas. Los rangos de búsqueda se acuerdan con el usuario.

## Hipótesis de partida
| Elemento | Valor de partida |
|---|---|
| Entrada compras | RSI <= 35 (ventas: simétrico) |
| Recompra | cada 3 x ATR en contra |
| Multiplicadores de referencia | 1,5 / 3,06 / 5,36 (sin validar; con lote 0,01 se sustituyen por secuencia de lotes enteros) |
| Secuencia candidata de lotes | 0,01 / 0,02 / 0,03 / 0,05 |
| TP de cesta | precio medio +/- 10% ATR |
| Stop de cesta | obligatorio |

## Decisiones abiertas (cerrar antes de escribir código)
- [ ] Periodo del RSI y del ATR.
- [ ] Temporalidad de entrada y temporalidad del ATR (misma o distinta).
- [ ] ATR congelado al abrir la cesta o recalculado en cada nivel.
- [ ] ATR usado para el TP: el de apertura o el actual.
- [ ] Stop de cesta: en USD o en % de balance; sobre equity.
- [ ] Cesta de compras y de ventas a la vez en el mismo par: permitido o no.
- [ ] Número de niveles máximo.
- [ ] Filtros: spread máximo, horario, noticias, cierre de fin de semana, rollover.
- [ ] Qué hace el robot tras un stop (pausa, reanudación).
- [ ] Rangos de búsqueda de cada parámetro.

## Requisitos del EA
- Lee del símbolo lote mínimo, paso y dígitos; nunca valores fijos.
- Identificador (Magic Number) distinto por robot.
- Volcado a CSV con columnas `time,balance,equity`, una fila por barra o por intervalo fijo,
  para que `scripts/portfolio_analysis.py` calcule el flotante conjunto.
- En MT5, solo en cuenta de tipo hedging (si no, las cestas no son equivalentes a MT4).

## Chequeo de coste
Con temporalidades bajas el ATR es pequeño, y el TP del 10% del ATR puede quedar
del orden del spread. Por cada par y temporalidad, el TP del nivel 1 debe superar
claramente spread + comisión, con datos reales de `costs.md`.
