#!/usr/bin/env python3
"""Análisis de portfolio de robots a partir de sus curvas de equity.

Entrada: un CSV por robot con columnas time,balance,equity (los vuelca el EA en
el Strategy Tester). Todos deben haberse probado con el mismo depósito inicial.

Calcula, para cada combinación de hasta --max-bots robots:
  - pérdida flotante máxima desde 0 (depósito inicial), en USD y %
  - drawdown desde máximo de equity, en USD y %
  - correlación media entre los cambios diarios de equity
  - (opcional) distribución de la pérdida flotante máxima con remuestreo por bloques

Uso:
  python3 -I portfolio_analysis.py --deposit 5500 --limit-pct 10 a.csv b.csv c.csv
"""
import argparse
import itertools
from pathlib import Path

import numpy as np
import pandas as pd


def load(path, deposit):
    df = pd.read_csv(path, parse_dates=["time"])
    missing = {"time", "equity"} - set(df.columns)
    if missing:
        raise SystemExit(f"{path}: faltan columnas {sorted(missing)}")
    s = df.set_index("time")["equity"].sort_index()
    s = s[~s.index.duplicated(keep="last")]
    return (s - deposit).rename(Path(path).stem)  # P&L flotante respecto al depósito


def combine(series_list):
    df = pd.concat(series_list, axis=1).sort_index()
    df = df.ffill().fillna(0.0)  # antes de su primer dato un robot aporta 0
    return df


def metrics(pnl, deposit):
    equity = deposit + pnl
    max_float_loss = max(0.0, -pnl.min())
    dd = (equity.cummax() - equity).max()
    return {
        "max_float_loss_usd": max_float_loss,
        "max_float_loss_pct": 100 * max_float_loss / deposit,
        "max_dd_peak_usd": dd,
        "max_dd_peak_pct": 100 * dd / deposit,
        "final_pnl_usd": pnl.iloc[-1],
    }


def mean_corr(df, cols):
    if len(cols) < 2:
        return np.nan
    daily = df[list(cols)].resample("1D").last().ffill().diff().dropna()
    c = daily.corr().values
    return c[np.triu_indices(len(cols), 1)].mean()


def bootstrap_max_loss(df, cols, deposit, n=1000, block=10, seed=0):
    daily = df[list(cols)].resample("1D").last().ffill().diff().dropna().sum(axis=1).values
    rng = np.random.default_rng(seed)
    L = len(daily)
    out = np.empty(n)
    for i in range(n):
        starts = rng.integers(0, max(1, L - block + 1), size=int(np.ceil(L / block)))
        path = np.concatenate([daily[s:s + block] for s in starts])[:L].cumsum()
        out[i] = max(0.0, -path.min())
    return np.percentile(out, [50, 95, 99])


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("csv", nargs="+")
    ap.add_argument("--deposit", type=float, required=True)
    ap.add_argument("--limit-pct", type=float, required=True, help="límite de Axi en %% (p. ej. 10)")
    ap.add_argument("--accept-pct", type=float, default=None,
                    help="criterio de aceptación de pérdida flotante conjunta en %% (p. ej. 5)")
    ap.add_argument("--max-bots", type=int, default=3)
    ap.add_argument("--bootstrap", action="store_true")
    a = ap.parse_args()

    series = [load(p, a.deposit) for p in a.csv]
    df = combine(series)
    names = list(df.columns)
    limit_usd = a.deposit * a.limit_pct / 100
    rows = []
    for k in range(1, min(a.max_bots, len(names)) + 1):
        for cols in itertools.combinations(names, k):
            m = metrics(df[list(cols)].sum(axis=1), a.deposit)
            m["bots"] = "+".join(cols)
            m["corr_media"] = mean_corr(df, cols)
            m["en_limite_axi"] = m["max_float_loss_usd"] >= limit_usd
            if a.accept_pct is not None:
                m["cumple_aceptacion"] = m["max_float_loss_pct"] <= a.accept_pct
            if a.bootstrap:
                p50, p95, p99 = bootstrap_max_loss(df, cols, a.deposit)
                m["boot_p95_usd"], m["boot_p99_usd"] = p95, p99
            rows.append(m)
    out = pd.DataFrame(rows).sort_values("max_float_loss_usd")
    pd.set_option("display.width", 200, "display.max_columns", 20)
    print(f"Límite Axi: {limit_usd:.0f} USD ({a.limit_pct}% de {a.deposit:.0f})")
    print(out.round(2).to_string(index=False))


if __name__ == "__main__":
    main()
