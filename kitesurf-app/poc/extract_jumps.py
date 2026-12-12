"""Preuve de concept : extraire les sauts de kitesurf depuis Garmin Connect.

Les sauts ne sont pas des donnees Garmin natives : ils sont ecrits dans le
fichier FIT par la data field Connect IQ de Surfr ("developer fields").
Ce script :
  1. liste les activites kiteboarding via la Garmin Personal API,
  2. telecharge le fichier FIT original de chacune,
  3. lit les developer fields et en sort un saut par ligne.

Usage :
  pip install garmin-fit-sdk
  export GARMIN_PERSONAL_API_KEY=...   # https://connect.garmin.com/app/settings/personalApiToken
  python extract_jumps.py --out sessions.json

Format reconstruit a la main (a confirmer) du champ "jump" :
  [hauteur_m, temps_en_l_air_s, distance_m, ?]
"approachspeed"[0] est en m/s, "gps" = [lat_debut, lon_debut, lat_fin, lon_fin],
"timestamps"[0] = heure unix du saut, "jumpchart" = profil de hauteur du saut.
"""
import argparse
import io
import json
import os
import urllib.request
import zipfile

from garmin_fit_sdk import Decoder, Stream

HOST = "https://personal.connectapi.garmin.com"


def token() -> str:
    req = urllib.request.Request(
        HOST + "/personalapitoken-service/personal-api/personal-api-key/token",
        method="POST",
        headers={"Authorization": "ApiKey " + os.environ["GARMIN_PERSONAL_API_KEY"]},
    )
    return urllib.request.urlopen(req, timeout=30).read().decode().strip()


def get(path: str, tok: str, raw: bool = False):
    req = urllib.request.Request(HOST + path, headers={"Authorization": "Bearer " + tok})
    body = urllib.request.urlopen(req, timeout=120).read()
    return body if raw else json.loads(body or "null")


def kite_activities(tok: str):
    acts, start = [], 0
    while True:
        page = get(f"/activitylist-service/activities/search/activities?start={start}&limit=100", tok)
        if not page:
            return acts
        acts += [a for a in page if a["activityType"]["typeKey"].startswith("kite")]
        start += 100


def fit_bytes(activity_id: int, tok: str) -> bytes:
    data = get(f"/download-service/files/activity/{activity_id}", tok, raw=True)
    if data[:2] == b"PK":  # Garmin renvoie un zip
        z = zipfile.ZipFile(io.BytesIO(data))
        data = z.read(z.namelist()[0])
    return data


def jumps_from_fit(data: bytes) -> list[dict]:
    msgs, _ = Decoder(Stream.from_byte_array(bytearray(data))).read()
    names = {f["key"]: f["field_name"] for f in msgs.get("field_description_mesgs", [])}
    jumps = {}
    for rec in msgs.get("record_mesgs", []):
        dev = {names.get(k, k): v for k, v in rec.get("developer_fields", {}).items()}
        jump, ts = dev.get("jump"), dev.get("timestamps")
        if not (jump and any(jump) and ts):
            continue
        # La meme valeur est repetee sur plusieurs records : on deduplique.
        jumps[tuple(ts)] = {
            "timestamp": ts[0],
            "height_m": round(jump[0], 2),
            "hangtime_s": round(jump[1], 2),
            "distance_m": round(jump[2], 1),
            "approach_speed_kmh": round(dev["approachspeed"][0] * 3.6, 1) if dev.get("approachspeed") else None,
            "gps": dev.get("gps"),
        }
    return sorted(jumps.values(), key=lambda j: j["timestamp"])


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", default="sessions.json")
    args = parser.parse_args()
    tok = token()
    sessions = []
    for act in kite_activities(tok):
        jumps = jumps_from_fit(fit_bytes(act["activityId"], tok))
        sessions.append({
            "id": act["activityId"],
            "date": act["startTimeLocal"],
            "name": act["activityName"],
            "distance_km": round((act.get("distance") or 0) / 1000, 1),
            "jumps": jumps,
        })
        best = max((j["height_m"] for j in jumps), default=0)
        print(f"{act['startTimeLocal'][:10]}  {act['activityName'][:24]:24}  {len(jumps):3} sauts  max {best} m")
    with open(args.out, "w") as f:
        json.dump(sessions, f, indent=1)


if __name__ == "__main__":
    main()
