"""Rejoue une session enregistree par l'app montre et compare les detections.

  python replay_fit.py session_kitejumps.fit [--reference session_surfr.fit]

* Relit les donnees brutes que l'app ecrit dans le FIT (accel_mag a 25 Hz,
  baro_raw a 5 Hz, GPS) et les repasse dans jump_detector.py.
* Affiche les sauts detectes en direct par la montre et ceux du detecteur Python
  (utile apres avoir change un seuil : on voit l'effet sans retourner sur l'eau).
* --reference : un FIT de la meme session enregistre avec Surfr sur une 2e montre.
  On apparie les sauts a +/- 3 s et on calcule rappel, precision et erreur de hauteur.
"""
import argparse
import sys
from pathlib import Path

from garmin_fit_sdk import Decoder, Stream

from jump_detector import JumpDetector, Params

SEMI = 180.0 / 2**31


def decode(path):
    msgs, errors = Decoder(Stream.from_byte_array(bytearray(Path(path).read_bytes()))).read()
    if errors:
        print("Avertissements de decodage :", errors, file=sys.stderr)
    names = {f["key"]: f["field_name"] for f in msgs.get("field_description_mesgs", [])}
    records = []
    for r in msgs.get("record_mesgs", []):
        dev = {names.get(k, k): v for k, v in r.get("developer_fields", {}).items()}
        records.append((r, dev))
    return records


def replay(records, params):
    det = JumpDetector(params)
    t0 = records[0][0]["timestamp"].timestamp()
    for r, dev in records:
        t = r["timestamp"].timestamp() - t0
        if r.get("position_lat") is not None:
            det.add_location(t, r["position_lat"] * SEMI, r["position_long"] * SEMI)
        baro = dev.get("baro_raw") or []
        for i, pa in enumerate(baro):
            det.add_pressure(t - 1 + (i + 1) / len(baro), pa)
        mags = dev.get("accel_mag") or []
        for i, m in enumerate(mags):
            det.add_accel(t - 1 + (i + 1) / len(mags), m, 0, 0)
    return det.jumps, t0


def watch_jumps(records, t0):
    out, last = [], 0
    for r, dev in records:
        idx = dev.get("jump_index") or 0
        if idx > last and dev.get("jump_height"):
            out.append((r["timestamp"].timestamp() - t0, dev["jump_height"], dev.get("jump_hangtime")))
            last = idx
    return out


def surfr_jumps(path, t0):
    seen = {}
    for r, dev in decode(path):
        ts, j = dev.get("timestamps"), dev.get("jump")
        if ts and j and any(j):
            seen[tuple(ts)] = (ts[0] - t0, j[0], j[1])
    return sorted(seen.values())


def compare(found, ref, tol=3.0):
    used, pairs = set(), []
    for f in found:
        best = min((i for i in range(len(ref)) if i not in used and abs(ref[i][0] - f[0]) <= tol),
                   key=lambda i: abs(ref[i][0] - f[0]), default=None)
        if best is not None:
            used.add(best)
            pairs.append((f, ref[best]))
    tp = len(pairs)
    print(f"  reference : {len(ref)} sauts | detectes : {len(found)} | communs : {tp}")
    print(f"  rappel {tp / max(1, len(ref)):.0%}   precision {tp / max(1, len(found)):.0%}")
    if pairs:
        err = sum(abs(f[1] - r[1]) for f, r in pairs) / tp
        print(f"  erreur moyenne de hauteur : {err:.2f} m")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("fit")
    ap.add_argument("--reference")
    args = ap.parse_args()
    records = decode(args.fit)
    if not any(dev.get("accel_mag") for _, dev in records):
        sys.exit("Ce FIT ne contient pas de donnees 'accel_mag' : il ne vient pas de l'app Kite Jumps.")
    jumps, t0 = replay(records, Params())
    live = watch_jumps(records, t0)
    print(f"Montre (en direct) : {len(live)} sauts | Python (rejoue) : {len(jumps)} sauts")
    for j in jumps:
        print(f"  t={j.takeoff_t:7.1f}s  {j.height_m:4.1f} m ({j.source})  {j.hangtime_s:3.1f} s  "
              f"{'' if j.distance_m is None else f'{j.distance_m:.0f} m'}")
    if args.reference:
        ref = surfr_jumps(args.reference, t0)
        print("Python vs reference :")
        compare([(j.takeoff_t, j.height_m) for j in jumps], ref)
        print("Montre vs reference :")
        compare([(t, h) for t, h, _ in live], ref)


if __name__ == "__main__":
    main()
