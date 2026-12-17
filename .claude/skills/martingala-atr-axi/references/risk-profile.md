# Perfil de riesgo (parametrizable)

Si cambia un dato, se cambia aquí y en ningún otro sitio.

## Confirmado por el usuario
| Dato | Valor |
|---|---|
| Cuenta | 5.500 USD reales (Axi Select) |
| Límite de pérdida | 10%, medido en flotante, desde 0 |
| Límite en USD | 550 USD |
| Protección global | Centinela (programa propio del usuario) sobre el flotante de la cuenta, con precisión alta |
| Corte de Centinela | 7% (385 USD) |
| Plataforma real | MT4 (Axi Select real) |
| Cuenta MT5 | tipo hedging |
| Apalancamiento | escrito como "1.100" por el usuario; se interpreta 1:100 (confirmar) |
| Entorno de backtests | PC del usuario, MT5, con Claude Code en local |
| Fuente de costes | Centinela y AlgoTap (programa de pago con datos de comisiones) |
| Robots | máximo 3 |
| Temporalidades | H1, M30, M15 (no más bajas) |
| Lote base | 0,01 (secuencias de lotes enteros) |
| Alcance | solo Forex y Axi Select |

## A confirmar (no asumir)
- Apalancamiento exacto (1:100 u otro) y margen resultante.
- Reglas de Axi sobre estrategias permitidas (martingala/grid/EAs), cuarentenas y fases.
- Fórmula del Edge Score.

## Propuesta de criterios (el usuario decide)
- Corte de Centinela 7% (385 USD) ya decidido: deja 165 USD de colchón sobre el límite de 550 USD.
- Aceptación en backtest: drawdown flotante máximo del portfolio entre 4% y 5% (220-275 USD).
- Stop de cesta por robot: aproximadamente 1-1,5% (55-80 USD).

Son órdenes de magnitud. Los valores finales salen del tester con costes reales.

## Métricas proxy (mientras no se conozca el Edge Score)
Drawdown flotante frente a cerrado, Sharpe/Sortino, % de meses positivos,
tiempo máximo bajo el agua, pérdida esperada por stop frente a ganancia media por cesta.
