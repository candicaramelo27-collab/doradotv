---
name: martingala-atr-axi
description: >
  Diseña, prueba y valida un portfolio pequeño (máximo 3 robots) de martingalas
  por volatilidad (ATR) en Forex, creadas y validadas en MetaTrader 5 para una
  cuenta Axi Select de 5.500 USD con límite de pérdida flotante del 10%, y las
  porta después a MT4 con paridad comprobada. Úsala cuando el usuario pida crear,
  optimizar, validar o combinar robots de promediado/martingala ATR, calcular su
  riesgo conjunto, o preparar el port MT5 -> MT4.
---

# Portfolio de martingalas ATR para Axi Select

Reglas generales (aplican a todas las fases):

- **No inventes datos ni resultados.** Las métricas de backtest solo existen si
  vienen de un informe real del Strategy Tester que el usuario aporta o que se
  ejecuta en una máquina con MT5. Si algo no se ha medido, dilo.
- **Los parámetros del vídeo son una hipótesis de partida**, no reglas. Se
  optimizan dentro de rangos que se acuerdan con el usuario.
- **Cifras de riesgo y reglas de Axi: lee `references/risk-profile.md`.** Lo marcado
  "a confirmar" no se da por cierto.
- **Máximo 3 robots.** Menos correlación, menos errores, mejor para una cuenta pequeña.
- **Antes de pasar de fase, cumple su puerta de control** y enseña el resultado al usuario.
- Pregunta antes de cualquier acción que no se haya pedido (commit, push, borrar).

## Fase 1: Perfil y costes
- Confirma con el usuario los datos "a confirmar" de `references/risk-profile.md`.
- Rellena `references/costs.md` con spread, comisión y swap reales por par
  (aporta el usuario con sus herramientas).
- **Puerta:** perfil sin pendientes críticos y costes de los pares candidatos cargados.

## Fase 2: Especificación
- Completa `references/strategy-spec.md`: todas las decisiones abiertas cerradas
  por escrito y rangos de búsqueda acordados, antes de escribir el EA.
- Lotaje en pasos enteros de lote (base 0,01). Nada de multiplicadores
  decimales sin redondear: se optimizan secuencias de lotes.
- Temporalidades permitidas: H1, M30, M15. Nunca por debajo (calidad de datos).
- **Puerta:** especificación sin casillas abiertas, aprobada por el usuario.

## Fase 3: Backtest por par en MT5
- Datos: `scripts/dukascopy_descargar.py` baja M1 de Dukascopy a CSV y `ea/CrearSimboloPersonalizado.mq5`
  crea el símbolo personalizado (o Darwinex a tick). Costes reales de `costs.md`. IS 2021-01-01 a 2024-12-31; OOS 2025-01-01 a 2026-11-30, usado una sola vez.
  Elige zonas estables de parámetros, no picos.
- Estrés: spread +50%, y los periodos de crisis disponibles.
- El EA debe volcar a CSV `time,balance,equity` (ver strategy-spec.md) para la fase 4.
- `scripts/lanzar_tester.py` genera el `.ini` del Probador (backtest u optimización, con `InpCut` para las mitades) y puede lanzar el terminal.
- El EA con `InpCut` vuelca las cifras de cada mitad a `Common\Files\MartingalaATR\frames.csv`;
  `scripts/analizar_barrido.py` aplica el método de selección de strategy-spec.md.
- **Puerta:** por par, el drawdown flotante del backtest y el peor stop de cesta
  caben en el presupuesto de riesgo; el TP supera claramente el coste (spread+comisión).

## Fase 4: Portfolio
- Ejecuta `scripts/portfolio_analysis.py` con los CSV de equity de cada candidato.
  Compara combinaciones de hasta 3 robots y elige por drawdown flotante
  conjunto y correlación de curvas.
- **Puerta:** drawdown flotante conjunto dentro del criterio de aceptación del perfil de riesgo.

## Fase 5: Port a MT4 y paridad
- Sigue `references/mt4-parity.md`. Misma lógica, misma especificación.
- **Puerta:** log de operaciones MT5 y MT4 equivalentes sobre el mismo periodo
  en demo, y después forward test con lote mínimo.
