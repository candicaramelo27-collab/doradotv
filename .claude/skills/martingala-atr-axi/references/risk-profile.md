# Perfil de riesgo (parametrizable)

Si cambia un dato, se cambia aquí y en ningún otro sitio.

## Confirmado por el usuario
| Dato | Valor |
|---|---|
| Cuenta | 5.500 USD reales (Axi Select) |
| Límite de pérdida | 10%, medido en flotante, desde 0 |
| Límite en USD | 550 USD |
| Protección global | Centinela (programa propio del usuario): corta en la cifra que el usuario fije |
| Robots | máximo 3 |
| Temporalidades | H1, M30, M15 (no más bajas) |
| Lote base | 0,01 (secuencias de lotes enteros) |
| Alcance | solo Forex y Axi Select |

## A confirmar (no asumir)
- Cifra de corte de Centinela y si actúa sobre el flotante total de la cuenta.
- Plataforma de la cuenta real: MT4 o MT5.
- Tipo de cuenta MT5 (hedging o netting) y apalancamiento.
- Reglas de Axi sobre estrategias permitidas (martingala/grid/EAs), cuarentenas y fases.
- Fórmula del Edge Score.

## Propuesta de criterios (el usuario decide)
- Corte de Centinela: 7% (385 USD), dejando 165 USD de colchón.
- Aceptación en backtest: drawdown flotante máximo del portfolio entre 4% y 5% (220-275 USD).
- Stop de cesta por robot: aproximadamente 1-1,5% (55-80 USD).

Son órdenes de magnitud. Los valores finales salen del tester con costes reales.

## Métricas proxy (mientras no se conozca el Edge Score)
Drawdown flotante frente a cerrado, Sharpe/Sortino, % de meses positivos,
tiempo máximo bajo el agua, pérdida esperada por stop frente a ganancia media por cesta.
