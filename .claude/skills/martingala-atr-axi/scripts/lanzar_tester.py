#!/usr/bin/env python3
"""Genera el .ini del Probador de MT5 para MartingalaATR y, si se pide, lanza el terminal.

Ejemplos:
  # Un backtest (solo escribe el .ini):
  python3 -I lanzar_tester.py --experto MartingalaATR --simbolo EURUSD_DK --tf H1 \
      --desde 2021-01-01 --hasta 2024-12-31 --salida-ini C:/mt5/prueba.ini \
      --param InpRsiEntry=35 --param InpDistAtr=3

  # Optimizacion genetica con rangos y las dos mitades del IS:
  python3 -I lanzar_tester.py ... --optimizar genetica --rango InpRsiEntry=30:5:40 \
      --rango InpDistAtr=2:0.5:4 --param InpCut="2023.01.01 00:00" --criterio 6

  # Lanzar y esperar (Windows):  anadir  --terminal "C:/Program Files/MetaTrader 5/terminal64.exe" --lanzar

Claves del .ini contrastadas con otra implementacion publica (Model 0 ticks generados, 1 OHLC de 1 minuto,
2 precios de apertura, 4 ticks reales; Leverage numerico; ExecutionMode=0; Optimization 1 completa / 2 genetica;
OptimizationCriterion 6 = personalizado; seccion [TesterInputs] con 'valor||inicio||paso||fin||Y').
NO se ha probado contra un terminal real: revisa el .ini generado la primera vez.
"""
import argparse
import datetime as dt
import glob
import os
import subprocess
import sys

MODELOS = {"ticks": 0, "ohlc": 1, "apertura": 2, "ticks-reales": 4}
OPTIMIZACION = {"no": 0, "completa": 1, "genetica": 2}
TF_PERMITIDAS = {"M15", "M30", "H1", "H4"}


def construir_ini(a):
    if a.tf not in TF_PERMITIDAS:
        raise SystemExit(f"Temporalidad {a.tf} no permitida (usa {sorted(TF_PERMITIDAS)}; nunca por debajo de M15).")
    lineas = ["[Tester]",
              f"Expert={a.experto}",
              f"Symbol={a.simbolo}",
              f"Period={a.tf}",
              f"Model={MODELOS[a.modelo]}",
              f"FromDate={a.desde:%Y.%m.%d}",
              f"ToDate={a.hasta:%Y.%m.%d}",
              f"Deposit={a.deposito:g}",
              f"Currency={a.moneda}",
              f"Leverage={a.apalancamiento}",
              "ExecutionMode=0",
              f"Optimization={OPTIMIZACION[a.optimizar]}"]
    if a.optimizar != "no":
        lineas.append(f"OptimizationCriterion={a.criterio}")
    lineas += [f"Report={a.informe}", "ReplaceReport=1", "ShutdownTerminal=1", "Visual=0", "", "[TesterInputs]"]
    rangos = {}
    for r in a.rango:
        nombre, _, spec = r.partition("=")
        ini, paso, fin = spec.split(":")
        rangos[nombre] = (ini, paso, fin)
    fijos = {}
    for p in a.param:
        nombre, _, valor = p.partition("=")
        fijos[nombre] = valor
    for nombre, (ini, paso, fin) in rangos.items():
        lineas.append(f"{nombre}={ini}||{ini}||{paso}||{fin}||Y")
    for nombre, valor in fijos.items():
        if nombre in rangos:
            raise SystemExit(f"{nombre} esta a la vez en --param y --rango.")
        lineas.append(f"{nombre}={valor}")
    return "\r\n".join(lineas) + "\r\n"


def borrar_cache(datos):
    """MT5 devuelve resultados guardados si repites una optimizacion identica: se borran los .opt."""
    archivos = glob.glob(os.path.join(datos, "Tester", "cache", "*.opt"))
    for f in archivos:
        os.remove(f)
    print(f"Cache del Probador: {len(archivos)} ficheros .opt borrados en {datos}")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--experto", required=True, help="ruta del EA relativa a MQL5\\Experts, sin extension")
    ap.add_argument("--simbolo", required=True)
    ap.add_argument("--tf", required=True)
    ap.add_argument("--desde", required=True, type=dt.date.fromisoformat)
    ap.add_argument("--hasta", required=True, type=dt.date.fromisoformat)
    ap.add_argument("--modelo", choices=sorted(MODELOS), default="ticks")
    ap.add_argument("--deposito", type=float, default=5500)
    ap.add_argument("--moneda", default="USD")
    ap.add_argument("--apalancamiento", type=int, default=100)
    ap.add_argument("--optimizar", choices=sorted(OPTIMIZACION), default="no")
    ap.add_argument("--criterio", type=int, default=6, help="6 = personalizado (OnTester del EA)")
    ap.add_argument("--param", action="append", default=[], help="Nombre=valor (repetible)")
    ap.add_argument("--rango", action="append", default=[], help="Nombre=inicio:paso:fin (repetible)")
    ap.add_argument("--informe", default="informe_martingala_atr")
    ap.add_argument("--salida-ini", required=True)
    ap.add_argument("--terminal", help="ruta de terminal64.exe")
    ap.add_argument("--portable", action="store_true")
    ap.add_argument("--lanzar", action="store_true", help="lanza el terminal y espera a que termine")
    ap.add_argument("--datos", help="carpeta de datos de MT5 (para --borrar-cache)")
    ap.add_argument("--borrar-cache", action="store_true")
    ap.add_argument("--espera-max", type=int, default=6 * 3600, help="segundos maximos de espera")
    a = ap.parse_args()

    if a.hasta < a.desde:
        raise SystemExit("--hasta es anterior a --desde")
    ini = construir_ini(a)
    with open(a.salida_ini, "w", newline="") as f:
        f.write(ini)
    print(f".ini escrito en {a.salida_ini}")

    if a.borrar_cache:
        if not a.datos:
            raise SystemExit("--borrar-cache necesita --datos")
        borrar_cache(a.datos)
    if a.lanzar:
        if not a.terminal:
            raise SystemExit("--lanzar necesita --terminal")
        cmd = [a.terminal, f"/config:{os.path.abspath(a.salida_ini)}"] + (["/portable"] if a.portable else [])
        print("Lanzando:", " ".join(cmd))
        try:
            r = subprocess.run(cmd, timeout=a.espera_max)
        except subprocess.TimeoutExpired:
            raise SystemExit("El terminal no termino a tiempo.")
        print(f"Terminal terminado (codigo {r.returncode}). El informe y los CSV estan en la carpeta de datos de MT5.")


if __name__ == "__main__":
    main()
