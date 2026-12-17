#!/usr/bin/env python3
"""Descarga velas M1 (precio BID) de Dukascopy y las guarda en CSV para
ea/CrearSimboloPersonalizado.mq5.

Uso:
  python3 -I dukascopy_descargar.py EURUSD --desde 2021-01-01 --hasta 2026-11-30 --salida dk_EURUSD_M1.csv

Formato de salida (con cabecera):  time,open,high,low,close,tick_volume
  time = AAAA.MM.DD HH:MM en hora de servidor tipo MetaTrader (GMT+2, y GMT+3 con el horario
  de verano de EE. UU.). Con --zona utc se deja en UTC. COMPRUEBA que coincide con las velas
  de tu bróker antes de fiarte (ver references/strategy-spec.md).

Formato de Dukascopy (comprobado contra otra implementacion publica, no contra el servidor desde
este entorno): un fichero .bi5 por dia y simbolo, comprimido con LZMA; cada registro son 24 bytes
big-endian ">IIIIIf" = segundos desde las 00:00 UTC del dia, apertura, cierre, minimo, maximo
(enteros: precio x 10^decimales) y volumen. El mes de la URL empieza en 0.
Solo usa la libreria estandar. No envia nada: solo descarga.
"""
import argparse
import datetime as dt
import http.client
import lzma
import struct
import sys
import threading
import time
from concurrent.futures import ThreadPoolExecutor

HOST = "datafeed.dukascopy.com"
REGISTRO = struct.Struct(">IIIIIf")


def decimales(simbolo):
    return 3 if simbolo.upper().endswith("JPY") else 5


def ruta_dia(simbolo, dia):
    return f"/datafeed/{simbolo}/{dia.year}/{dia.month - 1:02d}/{dia.day:02d}/BID_candles_min_1.bi5"


def parsear_dia(datos, dia, dec):
    """bytes del .bi5 de un dia -> lista de (datetime UTC, open, high, low, close, volumen)."""
    if not datos:
        return []
    crudo = lzma.decompress(datos)
    if len(crudo) % REGISTRO.size:
        raise ValueError(f"{dia}: tamano {len(crudo)} no multiplo de {REGISTRO.size}")
    base = dt.datetime(dia.year, dia.month, dia.day)
    esc = 10 ** dec
    filas = []
    for seg, o, c, lo, hi, vol in REGISTRO.iter_unpack(crudo):
        filas.append((base + dt.timedelta(seconds=seg), o / esc, hi / esc, lo / esc, c / esc, vol))
    return filas


def _n_domingo(anio, mes, n):
    """n-esimo domingo del mes (n=1 es el primero)."""
    d = dt.date(anio, mes, 1)
    primero = d + dt.timedelta(days=(6 - d.weekday()) % 7)
    return primero + dt.timedelta(weeks=n - 1)


def verano_eeuu(t_utc):
    """True si t_utc cae en horario de verano de EE. UU. (2.o domingo de marzo 07:00 UTC a 1.er de noviembre 06:00 UTC).
    Los brokers cambian de hora con el mercado cerrado, asi que el desfase de unas horas no afecta a velas."""
    ini = dt.datetime.combine(_n_domingo(t_utc.year, 3, 2), dt.time(7, 0))
    fin = dt.datetime.combine(_n_domingo(t_utc.year, 11, 1), dt.time(6, 0))
    return ini <= t_utc < fin


def a_hora_servidor(t_utc, zona):
    if zona == "utc":
        return t_utc
    return t_utc + dt.timedelta(hours=3 if verano_eeuu(t_utc) else 2)


class Cliente:
    """Una conexion HTTPS persistente por hilo."""

    def __init__(self):
        self.local = threading.local()

    def _con(self):
        if getattr(self.local, "c", None) is None:
            self.local.c = http.client.HTTPSConnection(HOST, timeout=60)
        return self.local.c

    def _cerrar(self):
        c = getattr(self.local, "c", None)
        if c is not None:
            try:
                c.close()
            except Exception:
                pass
        self.local.c = None

    def obtener(self, ruta, reintentos=6):
        """bytes del fichero; b'' si no existe (404: fin de semana o festivo)."""
        for k in range(reintentos):
            try:
                c = self._con()
                c.request("GET", ruta, headers={"User-Agent": "Mozilla/5.0", "Connection": "keep-alive"})
                r = c.getresponse()
                datos = r.read()
                if r.status == 200:
                    return datos
                if r.status == 404:
                    return b""
                self._cerrar()
                time.sleep(min(5 * (k + 1), 30) if r.status in (403, 429, 503) else 2 * (k + 1))
            except (http.client.HTTPException, OSError, TimeoutError):
                self._cerrar()
                time.sleep(2 * (k + 1))
        raise RuntimeError(f"Sin respuesta tras {reintentos} intentos: {ruta}")


def dias(desde, hasta):
    d = desde
    while d <= hasta:
        if d.weekday() != 5:      # el sabado no hay datos
            yield d
        d += dt.timedelta(days=1)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("simbolo", help="p. ej. EURUSD, AUDCAD, USDJPY")
    ap.add_argument("--desde", required=True, type=dt.date.fromisoformat)
    ap.add_argument("--hasta", required=True, type=dt.date.fromisoformat)
    ap.add_argument("--salida", required=True)
    ap.add_argument("--zona", choices=["servidor", "utc"], default="servidor")
    ap.add_argument("--decimales", type=int, default=None, help="por defecto 3 en pares con JPY y 5 en el resto")
    ap.add_argument("--hilos", type=int, default=4)
    a = ap.parse_args()

    sim = a.simbolo.upper()
    dec = a.decimales if a.decimales is not None else decimales(sim)
    cli = Cliente()
    lista = list(dias(a.desde, a.hasta))

    def trabajo(d):
        return parsear_dia(cli.obtener(ruta_dia(sim, d)), d, dec)

    try:
        total, primera, ultima = descargar(a, sim, dec, cli, lista, trabajo)
    except RuntimeError as e:
        raise SystemExit(f"ERROR: {e}. Revisa la red o que datafeed.dukascopy.com sea accesible.")
    if total == 0:
        raise SystemExit("No se ha descargado ninguna vela: revisa el simbolo, las fechas y la red.")
    print(f"{sim}: {total} velas M1, {primera[0]:%Y-%m-%d %H:%M} a {ultima[0]:%Y-%m-%d %H:%M}.")
    print(f"Primer precio: {primera[1]:.{dec}f}. Compruebalo contra el grafico de tu broker (decimales y hora).")


def descargar(a, sim, dec, cli, lista, trabajo):
    total, primera, ultima, previa = 0, None, None, None
    with open(a.salida, "w", encoding="ascii", newline="\n") as f, ThreadPoolExecutor(max_workers=a.hilos) as ex:
        f.write("time,open,high,low,close,tick_volume\n")
        for i, filas in enumerate(ex.map(trabajo, lista), 1):
            for t_utc, o, h, lo, c, v in filas:
                t = a_hora_servidor(t_utc, a.zona)
                if previa is not None and t <= previa:
                    continue                      # duplicados o solapes del cambio de hora
                previa = t
                f.write(f"{t:%Y.%m.%d %H:%M},{o:.{dec}f},{h:.{dec}f},{lo:.{dec}f},{c:.{dec}f},{max(1, round(v))}\n")
                total += 1
                if primera is None:
                    primera = (t, o)
                ultima = (t, c)
            if i % 100 == 0:
                print(f"  {i}/{len(lista)} dias, {total} velas", file=sys.stderr)
    return total, primera, ultima


if __name__ == "__main__":
    main()
