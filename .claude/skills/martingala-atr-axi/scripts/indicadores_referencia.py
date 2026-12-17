#!/usr/bin/env python3
"""Referencia en Python de RSI y ATR tal como los calcula el EA (CalcRsi / CalcAtr de MartingalaATR.mq5).

Sirve para la paridad MT5 <-> MT4: el mismo calculo debe dar el mismo valor en las tres sitios (EA MT5, EA MT4 y esta referencia).
Definicion (velas CERRADAS, la mas antigua primero, HISTORY = 500 velas):
  RSI : semilla = media simple de los primeros `periodo` cambios; despues suavizado de Wilder.
  ATR : semilla = media simple de los primeros `periodo` rangos verdaderos; despues Wilder.

Uso:  python3 -I indicadores_referencia.py velas.csv [--periodo 14] [--n 500]
  velas.csv con cabecera y columnas time,open,high,low,close (como el de dukascopy_descargar.py);
  se usan las ULTIMAS --n velas del fichero y se imprime el RSI y el ATR de la ultima.
"""
import argparse
import csv


def rsi(cierres, periodo=14):
    if len(cierres) < periodo * 3:
        raise ValueError("pocas velas")
    gan = perd = 0.0
    for i in range(1, periodo + 1):
        d = cierres[i] - cierres[i - 1]
        gan += max(d, 0.0)
        perd += max(-d, 0.0)
    gan /= periodo
    perd /= periodo
    for i in range(periodo + 1, len(cierres)):
        d = cierres[i] - cierres[i - 1]
        gan = (gan * (periodo - 1) + max(d, 0.0)) / periodo
        perd = (perd * (periodo - 1) + max(-d, 0.0)) / periodo
    return 100.0 if perd == 0 else 100.0 - 100.0 / (1.0 + gan / perd)


def atr(altos, bajos, cierres, periodo=14):
    if len(cierres) < periodo * 3:
        raise ValueError("pocas velas")
    valor = 0.0
    for i in range(1, len(cierres)):
        tr = max(altos[i] - bajos[i], abs(altos[i] - cierres[i - 1]), abs(bajos[i] - cierres[i - 1]))
        if i <= periodo:
            valor += tr
            if i == periodo:
                valor /= periodo
        else:
            valor = (valor * (periodo - 1) + tr) / periodo
    return valor


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("csv")
    ap.add_argument("--periodo", type=int, default=14)
    ap.add_argument("--n", type=int, default=500)
    a = ap.parse_args()
    with open(a.csv, newline="") as f:
        filas = list(csv.DictReader(f))[-a.n:]
    h = [float(r["high"]) for r in filas]
    lo = [float(r["low"]) for r in filas]
    c = [float(r["close"]) for r in filas]
    print(f"Ultima vela: {filas[-1]['time']}  RSI={rsi(c, a.periodo):.4f}  ATR={atr(h, lo, c, a.periodo):.6f}")


if __name__ == "__main__":
    main()
