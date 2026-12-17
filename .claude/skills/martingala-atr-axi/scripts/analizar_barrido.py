#!/usr/bin/env python3
"""Ordena las configuraciones de un barrido del Probador (CSV frames.csv que escribe el EA con InpCut).

Metodo (references/strategy-spec.md):
  1. Una configuracion solo cuenta si GANA en las dos mitades del IS, con >= --min-ops operaciones
     y factor de beneficio >= --min-pf en cada una.
  2. Nota propia = min sobre las dos mitades de (rentabilidad anual % / peor caida %).
  3. Estabilidad: vecinas = un paso arriba o abajo en UN parametro del barrido con el resto igual.
     Se exige que >= --min-estable de las vecinas tambien cumplan (no se elige un pico aislado).
  4. Nota final = 0,5 x propia + 0,5 x media de las vecinas (las que no cumplen cuentan 0).

Uso:
  python3 -I analizar_barrido.py frames.csv --desde 2021-01-01 --corte 2023-01-01 --hasta 2024-12-31 \
      --deposito 5500 --salida ranking.csv

Aviso: con ~1.600 combinaciones por par, la mejor tiene parte de suerte (sesgo de seleccion). Las mitades
y las vecinas lo reducen, no lo eliminan: el OOS decide, y solo se usa una vez.
"""
import argparse
import csv
import datetime as dt
import sys

EPS_DD_PCT = 0.1   # suelo de la caida para no dividir por ~0


def leer(path):
    with open(path, newline="", encoding="utf-8-sig") as f:
        filas = list(csv.DictReader(f, delimiter=";"))
    if not filas:
        raise SystemExit("El CSV no tiene filas.")
    return filas


def parsear_params(txt):
    out = {}
    for par in txt.split("|"):
        if "=" in par:
            k, _, v = par.partition("=")
            try:
                out[k.strip()] = float(v.split("||")[0])
            except ValueError:
                pass
    return out


def evaluar(fila, deposito, anios, min_ops, min_pf):
    """(cumple, nota_propia, detalle)"""
    dep = float(fila["deposito"]) or deposito
    notas, det = [], []
    for h in (0, 1):
        k = h + 1
        beneficio = float(fila[f"beneficio{k}"])
        ops = float(fila[f"ops{k}"])
        pf = float(fila[f"pf{k}"])
        dd_pct = float(fila[f"dd{k}"]) / dep * 100
        anual = beneficio / dep * 100 / anios[h]
        det.append((anual, dd_pct, pf, ops))
        if beneficio <= 0 or ops < min_ops or pf < min_pf:
            return False, 0.0, det
        notas.append(anual / max(dd_pct, EPS_DD_PCT))
    return True, min(notas), det


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("csv")
    ap.add_argument("--desde", required=True, type=dt.date.fromisoformat)
    ap.add_argument("--corte", required=True, type=dt.date.fromisoformat)
    ap.add_argument("--hasta", required=True, type=dt.date.fromisoformat)
    ap.add_argument("--deposito", type=float, default=5500)
    ap.add_argument("--min-ops", type=int, default=20)
    ap.add_argument("--min-pf", type=float, default=1.2)
    ap.add_argument("--min-estable", type=float, default=0.75)
    ap.add_argument("--max-perdida-usd", type=float, default=None, help="descarta si la perdida flotante desde el deposito lo supera")
    ap.add_argument("--top", type=int, default=15)
    ap.add_argument("--salida")
    a = ap.parse_args()

    anios = [(a.corte - a.desde).days / 365.25, (a.hasta - a.corte).days / 365.25]
    if min(anios) <= 0:
        raise SystemExit("Las fechas --desde < --corte < --hasta deben estar en orden.")

    filas = leer(a.csv)
    configs = []
    for f in filas:
        p = parsear_params(f["parametros"])
        ok, nota, det = evaluar(f, a.deposito, anios, a.min_ops, a.min_pf)
        perdida = float(f["perdida_max"])
        if ok and a.max_perdida_usd is not None and perdida > a.max_perdida_usd:
            ok, nota = False, 0.0
        configs.append({"fila": f, "p": p, "ok": ok, "nota": nota, "det": det, "perdida": perdida})

    variables = sorted({k for c in configs for k in c["p"] if len({d["p"].get(k) for d in configs}) > 1})
    if not variables:
        raise SystemExit("No hay parametros que varien entre pasadas: no se puede medir la estabilidad.")
    valores = {k: sorted({d["p"][k] for d in configs if k in d["p"]}) for k in variables}
    indice = {tuple(c["p"].get(k) for k in variables): c for c in configs}

    ranking = []
    for c in configs:
        if not c["ok"]:
            continue
        clave = tuple(c["p"].get(k) for k in variables)
        vecinas = []
        for i, k in enumerate(variables):
            vs = valores[k]
            j = vs.index(c["p"][k])
            for jj in (j - 1, j + 1):
                if 0 <= jj < len(vs):
                    v = indice.get(clave[:i] + (vs[jj],) + clave[i + 1:])
                    if v is not None:
                        vecinas.append(v)
        if not vecinas:
            continue
        estab = sum(1 for v in vecinas if v["ok"]) / len(vecinas)
        media = sum(v["nota"] if v["ok"] else 0.0 for v in vecinas) / len(vecinas)
        final = 0.5 * c["nota"] + 0.5 * media
        ranking.append({**{k: c["p"][k] for k in variables},
                        "anual1_%": round(c["det"][0][0], 2), "anual2_%": round(c["det"][1][0], 2),
                        "dd1_%": round(c["det"][0][1], 2), "dd2_%": round(c["det"][1][1], 2),
                        "pf1": round(c["det"][0][2], 2), "pf2": round(c["det"][1][2], 2),
                        "ops1": int(c["det"][0][3]), "ops2": int(c["det"][1][3]),
                        "perdida_max_usd": round(c["perdida"], 2), "sl": int(float(c["fila"]["sl"])),
                        "estabilidad": round(estab, 2), "nota": round(final, 3), "_estable": estab >= a.min_estable})
    ranking.sort(key=lambda r: r["nota"], reverse=True)

    total = len(configs)
    cumplen = sum(1 for c in configs if c["ok"])
    estables = [r for r in ranking if r["_estable"]]
    print(f"{total} configuraciones; {cumplen} ganan en las dos mitades con los minimos; "
          f"{len(estables)} ademas con estabilidad >= {a.min_estable:.0%}.")
    print(f"Parametros que varian: {', '.join(variables)}")
    if not estables:
        print("Ninguna configuracion es estable: no se elige ninguna (mejor que elegir un pico aislado).")
    cols = variables + ["anual1_%", "anual2_%", "dd1_%", "dd2_%", "pf1", "pf2", "ops1", "ops2", "perdida_max_usd", "sl", "estabilidad", "nota"]
    for r in estables[:a.top]:
        print("  " + "  ".join(f"{c}={r[c]}" for c in cols))
    if a.salida:
        with open(a.salida, "w", newline="", encoding="utf-8") as f:
            w = csv.DictWriter(f, fieldnames=cols + ["_estable"], extrasaction="ignore")
            w.writeheader()
            w.writerows(ranking)
        print(f"Ranking completo en {a.salida}")


if __name__ == "__main__":
    main()
