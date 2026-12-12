"""Detecteur de sauts de kitesurf : implementation de reference.

C'est la version "laboratoire" de l'algorithme qui tourne sur la montre
(watch/source/JumpDetector.mc). Les deux doivent rester equivalentes :
on met au point ici, sur des fichiers enregistres, puis on reporte les
changements dans le code Monkey C.

Idee physique
-------------
* Sur l'eau, la planche tape dans le clapot : l'accelerometre au poignet
  vibre en permanence (signal "rugueux").
* En l'air, plus de clapot : le signal devient tres lisse. On n'est pas en
  chute libre (le kite nous porte), donc on ne cherche PAS un 0 g, on cherche
  du calme.
* A la reception, gros choc (souvent > 2 g) puis le clapot reprend.
* Le barometre donne la hauteur : l'altitude monte puis redescend.
* Le temps en l'air = reception - decollage. Si le barometre ne suffit pas,
  on estime la hauteur a partir du temps en l'air avec une relation calee
  sur 774 sauts mesures par Surfr : h = 0.742 * t + 0.375 (erreur moy. 0.55 m).

Tous les seuils ci-dessous sont des points de depart a calibrer sur de vraies
sessions enregistrees avec l'app montre.
"""
from __future__ import annotations

import math
from collections import deque
from dataclasses import dataclass, field


@dataclass
class Params:
    accel_hz: int = 25
    rough_window: int = 8          # echantillons pour mesurer la rugosite (0.32 s a 25 Hz)
    calm_thr_g: float = 0.06       # rugosite sous laquelle on considere le signal "calme"
    calm_min_s: float = 0.4        # duree de calme pour declarer un decollage
    pop_g: float = 1.6             # pic d'acceleration typique du "pop" au decollage
    pop_lookback_s: float = 1.0    # on cherche le pop jusqu'a 1 s avant le debut du calme
    land_g: float = 2.0            # choc de reception
    rough_land_thr_g: float = 0.15  # ou retour du clapot
    min_hang_s: float = 1.0
    max_hang_s: float = 12.0       # au-dela : pas un saut (montre posee, plage...)
    min_height_m: float = 1.0
    baro_baseline_s: float = 3.0   # fenetre avant decollage pour l'altitude de reference
    eval_delay_s: float = 1.0      # on attend 1 s apres la reception (retard du barometre)
    hang_to_height_a: float = 0.742
    hang_to_height_b: float = 0.375


@dataclass
class Jump:
    takeoff_t: float
    landing_t: float
    hangtime_s: float
    height_m: float
    height_baro_m: float | None
    height_hang_m: float
    distance_m: float | None
    source: str  # "baro" ou "hang"


def pressure_to_altitude(pa: float) -> float:
    """Altitude barometrique standard (m). Seules les differences comptent."""
    return 44330.0 * (1.0 - (pa / 101325.0) ** (1.0 / 5.255))


def haversine_m(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    r = 6371000.0
    p1, p2 = math.radians(lat1), math.radians(lat2)
    dp, dl = p2 - p1, math.radians(lon2 - lon1)
    a = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return 2 * r * math.asin(math.sqrt(a))


@dataclass
class JumpDetector:
    p: Params = field(default_factory=Params)

    def __post_init__(self):
        self._prev_m: float | None = None
        self._diffs: deque[float] = deque(maxlen=self.p.rough_window)
        self._state = "WATER"          # WATER -> AIR -> WATER, ou COOLDOWN apres un faux depart
        self._calm_count = 0
        self._calm_start_t = 0.0
        self._last_pop_t = -1e9
        self._takeoff_t = 0.0
        self._alts: deque[tuple[float, float]] = deque(maxlen=200)
        self._locs: deque[tuple[float, float, float]] = deque(maxlen=60)
        self._pending: list[tuple[float, float]] = []
        self.jumps: list[Jump] = []

    # ---- entrees -------------------------------------------------------
    def add_pressure(self, t: float, pa: float) -> None:
        if pa and pa > 0:
            self._alts.append((t, pressure_to_altitude(pa)))

    def add_location(self, t: float, lat: float, lon: float) -> None:
        self._locs.append((t, lat, lon))

    def add_accel(self, t: float, x_mg: float, y_mg: float, z_mg: float) -> list[Jump]:
        """Un echantillon accelerometre en milli-g. Renvoie les sauts finalises."""
        m = math.sqrt(x_mg * x_mg + y_mg * y_mg + z_mg * z_mg) / 1000.0
        if self._prev_m is not None:
            self._diffs.append(abs(m - self._prev_m))
        self._prev_m = m
        rough = sum(self._diffs) / len(self._diffs) if self._diffs else 1.0
        if m > self.p.pop_g:
            self._last_pop_t = t
        self._step(t, m, rough)
        return self._finalize(t)

    # ---- machine a etats ---------------------------------------------------
    def _step(self, t: float, m: float, rough: float) -> None:
        p = self.p
        if self._state == "WATER":
            if rough < p.calm_thr_g and len(self._diffs) == p.rough_window:
                if self._calm_count == 0:
                    self._calm_start_t = t
                self._calm_count += 1
                if self._calm_count >= p.calm_min_s * p.accel_hz:
                    pop_recent = self._calm_start_t - self._last_pop_t <= p.pop_lookback_s
                    self._takeoff_t = self._last_pop_t if pop_recent else self._calm_start_t
                    self._state = "AIR"
            else:
                self._calm_count = 0
        elif self._state == "AIR":
            if m > p.land_g or rough > p.rough_land_thr_g:
                self._pending.append((self._takeoff_t, t))
                self._state = "WATER"
                self._calm_count = 0
            elif t - self._takeoff_t > p.max_hang_s:
                self._state = "COOLDOWN"  # trop long : montre posee, pause sur la plage...
        elif self._state == "COOLDOWN":
            if rough > p.rough_land_thr_g:
                self._state = "WATER"
                self._calm_count = 0

    def _finalize(self, now: float) -> list[Jump]:
        done = []
        keep = []
        for takeoff, landing in self._pending:
            if now - landing < self.p.eval_delay_s:
                keep.append((takeoff, landing))
                continue
            j = self._evaluate(takeoff, landing)
            if j:
                self.jumps.append(j)
                done.append(j)
        self._pending = keep
        return done

    def _evaluate(self, takeoff: float, landing: float) -> Jump | None:
        p = self.p
        hang = landing - takeoff
        if hang < p.min_hang_s or hang > p.max_hang_s:
            return None
        h_hang = p.hang_to_height_a * hang + p.hang_to_height_b
        base = sorted(a for t, a in self._alts if takeoff - p.baro_baseline_s <= t <= takeoff)
        air = [a for t, a in self._alts if takeoff <= t <= landing + p.eval_delay_s]
        h_baro = None
        if base and len(air) >= 2:
            h_baro = max(air) - base[len(base) // 2]
        height, source = (h_baro, "baro") if h_baro is not None else (h_hang, "hang")
        if height < p.min_height_m:
            return None
        return Jump(takeoff, landing, round(hang, 2), round(height, 2),
                    None if h_baro is None else round(h_baro, 2), round(h_hang, 2),
                    self._distance(takeoff, landing), source)

    def _distance(self, takeoff: float, landing: float) -> float | None:
        if not self._locs:
            return None
        a = min(self._locs, key=lambda l: abs(l[0] - takeoff))
        b = min(self._locs, key=lambda l: abs(l[0] - landing))
        if abs(a[0] - takeoff) > 2 or abs(b[0] - landing) > 2:
            return None
        return round(haversine_m(a[1], a[2], b[1], b[2]), 1)
