# Costes reales por par (rellena el usuario)

Datos de la cuenta real de Axi Select. Sin estos datos no se puede aprobar ningún backtest.

| Par | Spread medio | Spread en horas malas | Comisión por lote | Swap largo | Swap corto | Fecha del dato |
|---|---|---|---|---|---|---|
|  |  |  |  |  |  |  |

Notas: indicar la fuente y si el spread es medio o típico.

Pendiente de comprobar: si el Probador aplica la comisión a un símbolo personalizado. Si no la aplica, hay que descontarla
(`InpCommissionPerLotUsd` solo la usa el EA para el tope por cesta, no la carga en el backtest).

Fuentes: Centinela y AlgoTap. Estos costes se aplican al símbolo personalizado
(los datos de Dukascopy/Darwinex traen sus propios spreads, que no son los de Axi).
