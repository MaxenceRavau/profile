"""Tests sur des signaux synthetiques. Lancer : python -m pytest kitesurf-app/detection"""
import math
import random

from jump_detector import JumpDetector, Params

HZ = 25
P0 = 101325.0
PA_PER_M = 12.0  # ~ 12 Pa par metre au niveau de la mer


def simulate(segments, seed=1):
    """segments : liste de (type, duree_s, hauteur_m). Renvoie le detecteur nourri."""
    rnd = random.Random(seed)
    det = JumpDetector(Params(accel_hz=HZ))
    t = 0.0
    for kind, dur, height in segments:
        n = int(dur * HZ)
        for i in range(n):
            if kind == "ride":      # clapot : magnitude tres bruitee autour de 1 g
                m = 1.0 + rnd.gauss(0, 0.35)
            elif kind == "calm":    # montre immobile (plage)
                m = 1.0 + rnd.gauss(0, 0.005)
            else:                   # saut : pop au debut, calme, choc a la fin
                if i < 3:
                    m = 2.4
                elif i >= n - 2:
                    m = 3.5
                else:
                    m = 0.8 + rnd.gauss(0, 0.01)
            alt = height * math.sin(math.pi * i / n) if kind == "jump" else 0.0
            det.add_accel(t, m * 1000.0, 0.0, 0.0)
            if i % (HZ // 5) == 0:  # barometre a 5 Hz
                det.add_pressure(t, P0 - alt * PA_PER_M + rnd.gauss(0, 1.0))
            t += 1.0 / HZ
    for _ in range(2 * HZ):  # on laisse le temps de finaliser
        det.add_accel(t, 1000.0 + rnd.gauss(0, 350), 0, 0)
        t += 1.0 / HZ
    return det


def test_one_big_jump():
    det = simulate([("ride", 10, 0), ("jump", 3.0, 4.0), ("ride", 10, 0)])
    assert len(det.jumps) == 1
    j = det.jumps[0]
    assert abs(j.hangtime_s - 3.0) < 0.3
    assert abs(j.height_m - 4.0) < 0.5
    assert j.source == "baro"


def test_several_jumps():
    det = simulate([("ride", 8, 0), ("jump", 2.5, 3.0), ("ride", 8, 0),
                    ("jump", 4.0, 6.0), ("ride", 8, 0)])
    assert [round(j.height_m) for j in det.jumps] == [3, 6]


def test_riding_only_gives_no_jump():
    det = simulate([("ride", 120, 0)])
    assert det.jumps == []


def test_standing_on_beach_is_not_a_jump():
    det = simulate([("ride", 5, 0), ("calm", 60, 0), ("ride", 5, 0)])
    assert det.jumps == []


def test_small_hop_below_min_height_is_ignored():
    det = simulate([("ride", 8, 0), ("jump", 1.2, 0.4), ("ride", 8, 0)])
    assert det.jumps == []


def test_hang_time_fallback_without_barometer():
    det = JumpDetector(Params(accel_hz=HZ))
    t = 0.0
    rnd = random.Random(2)
    for kind, dur in (("ride", 8), ("jump", 3.0), ("ride", 5)):
        n = int(dur * HZ)
        for i in range(n):
            if kind == "ride":
                m = 1.0 + rnd.gauss(0, 0.35)
            else:
                m = 2.4 if i < 3 else 3.5 if i >= n - 2 else 0.8
            det.add_accel(t, m * 1000, 0, 0)
            t += 1.0 / HZ
    assert len(det.jumps) == 1
    assert det.jumps[0].source == "hang"
    assert abs(det.jumps[0].height_m - (0.742 * 3.0 + 0.375)) < 0.3
