// Detecteur de sauts : portage de detection/jump_detector.py.
// Toute modification de l'algorithme se fait d'abord en Python (tests),
// puis est reportee ici. Les temps sont en millisecondes (entiers) depuis
// le debut de la session pour eviter les pertes de precision des Float.

import Toybox.Lang;
import Toybox.Math;

class Jump {
    public var takeoffMs as Number;
    public var landingMs as Number;
    public var hangS as Float;
    public var heightM as Float;
    public var heightFromBaro as Boolean;
    public var distanceM as Float;   // -1 si inconnue

    public function initialize(takeoff as Number, landing as Number, hang as Float,
                               height as Float, fromBaro as Boolean, dist as Float) {
        takeoffMs = takeoff;
        landingMs = landing;
        hangS = hang;
        heightM = height;
        heightFromBaro = fromBaro;
        distanceM = dist;
    }
}

class JumpDetector {
    // --- Parametres (memes valeurs que Params en Python) ---
    private const ROUGH_WINDOW = 8;
    private const CALM_THR_G = 0.06f;
    private const CALM_MIN_SAMPLES = 10;        // 0.4 s a 25 Hz (accelerometre a 25 Hz)
    private const POP_G = 1.6f;
    private const POP_LOOKBACK_MS = 1000;
    private const LAND_G = 2.0f;
    private const ROUGH_LAND_THR_G = 0.15f;
    private const MIN_HANG_MS = 1000;
    private const MAX_HANG_MS = 12000;
    private const MIN_HEIGHT_M = 1.0f;
    private const BARO_BASELINE_MS = 3000;
    private const EVAL_DELAY_MS = 1000;
    private const HANG_A = 0.742f;
    private const HANG_B = 0.375f;

    private const ALT_BUF = 100;   // 20 s a 5 Hz
    private const LOC_BUF = 30;

    private enum State { WATER, AIR, COOLDOWN }

    private var _state as Number = WATER;
    private var _prevM as Float = -1.0f;
    private var _diffs as Array<Float>;
    private var _diffIdx as Number = 0;
    private var _diffCount as Number = 0;
    private var _diffSum as Float = 0.0f;
    private var _calmCount as Number = 0;
    private var _calmStartMs as Number = 0;
    private var _lastPopMs as Number = -100000;
    private var _takeoffMs as Number = 0;

    // Tampons circulaires altitude (temps, valeur) et positions GPS
    private var _altT as Array<Number>;
    private var _altV as Array<Float>;
    private var _altIdx as Number = 0;
    private var _altCount as Number = 0;
    private var _locT as Array<Number>;
    private var _locLat as Array<Double>;
    private var _locLon as Array<Double>;
    private var _locIdx as Number = 0;
    private var _locCount as Number = 0;

    // Sauts en attente de finalisation (on attend le barometre)
    private var _pendingTakeoff as Number = -1;
    private var _pendingLanding as Number = -1;

    public function initialize() {
        _diffs = new Array<Float>[ROUGH_WINDOW];
        for (var i = 0; i < ROUGH_WINDOW; i++) { _diffs[i] = 0.0f; }
        _altT = new Array<Number>[ALT_BUF];
        _altV = new Array<Float>[ALT_BUF];
        _locT = new Array<Number>[LOC_BUF];
        _locLat = new Array<Double>[LOC_BUF];
        _locLon = new Array<Double>[LOC_BUF];
    }

    public function isAirborne() as Boolean {
        return _state == AIR;
    }

    public function addPressure(tMs as Number, pa as Float) as Void {
        if (pa <= 0) { return; }
        var alt = 44330.0f * (1.0f - Math.pow(pa / 101325.0f, 1.0f / 5.255f).toFloat());
        _altT[_altIdx] = tMs;
        _altV[_altIdx] = alt;
        _altIdx = (_altIdx + 1) % ALT_BUF;
        if (_altCount < ALT_BUF) { _altCount++; }
    }

    public function addLocation(tMs as Number, lat as Double, lon as Double) as Void {
        _locT[_locIdx] = tMs;
        _locLat[_locIdx] = lat;
        _locLon[_locIdx] = lon;
        _locIdx = (_locIdx + 1) % LOC_BUF;
        if (_locCount < LOC_BUF) { _locCount++; }
    }

    //! Un echantillon accelerometre (milli-g). Renvoie un saut finalise ou null.
    public function addAccel(tMs as Number, x as Number, y as Number, z as Number) as Jump? {
        var m = Math.sqrt(x * x + y * y + z * z).toFloat() / 1000.0f;
        if (_prevM >= 0) {
            var d = (m - _prevM).abs();
            _diffSum += d - _diffs[_diffIdx];
            _diffs[_diffIdx] = d;
            _diffIdx = (_diffIdx + 1) % ROUGH_WINDOW;
            if (_diffCount < ROUGH_WINDOW) { _diffCount++; }
        }
        _prevM = m;
        var rough = _diffCount > 0 ? _diffSum / _diffCount : 1.0f;
        if (m > POP_G) { _lastPopMs = tMs; }
        step(tMs, m, rough);
        return finalize(tMs);
    }

    private function step(tMs as Number, m as Float, rough as Float) as Void {
        if (_state == WATER) {
            if (rough < CALM_THR_G && _diffCount == ROUGH_WINDOW) {
                if (_calmCount == 0) { _calmStartMs = tMs; }
                _calmCount++;
                if (_calmCount >= CALM_MIN_SAMPLES) {
                    var popRecent = (_calmStartMs - _lastPopMs) <= POP_LOOKBACK_MS;
                    _takeoffMs = popRecent ? _lastPopMs : _calmStartMs;
                    _state = AIR;
                }
            } else {
                _calmCount = 0;
            }
        } else if (_state == AIR) {
            if (m > LAND_G || rough > ROUGH_LAND_THR_G) {
                _pendingTakeoff = _takeoffMs;
                _pendingLanding = tMs;
                _state = WATER;
                _calmCount = 0;
            } else if (tMs - _takeoffMs > MAX_HANG_MS) {
                _state = COOLDOWN;
            }
        } else {
            if (rough > ROUGH_LAND_THR_G) {
                _state = WATER;
                _calmCount = 0;
            }
        }
    }

    private function finalize(nowMs as Number) as Jump? {
        if (_pendingLanding < 0 || nowMs - _pendingLanding < EVAL_DELAY_MS) {
            return null;
        }
        var takeoff = _pendingTakeoff;
        var landing = _pendingLanding;
        _pendingTakeoff = -1;
        _pendingLanding = -1;
        return evaluate(takeoff, landing);
    }

    private function evaluate(takeoff as Number, landing as Number) as Jump? {
        var hangMs = landing - takeoff;
        if (hangMs < MIN_HANG_MS || hangMs > MAX_HANG_MS) { return null; }
        var hang = hangMs / 1000.0f;
        var height = HANG_A * hang + HANG_B;
        var fromBaro = false;

        // Altitude de reference = mediane avant decollage ; pic = max pendant le saut.
        var base = [] as Array<Float>;
        var peak = -100000.0f;
        var airCount = 0;
        for (var i = 0; i < _altCount; i++) {
            var t = _altT[i];
            var a = _altV[i];
            if (t >= takeoff - BARO_BASELINE_MS && t <= takeoff) { base.add(a); }
            if (t >= takeoff && t <= landing + EVAL_DELAY_MS) {
                airCount++;
                if (a > peak) { peak = a; }
            }
        }
        if (base.size() > 0 && airCount >= 2) {
            height = peak - median(base);
            fromBaro = true;
        }
        if (height < MIN_HEIGHT_M) { return null; }
        return new Jump(takeoff, landing, hang, height, fromBaro, distance(takeoff, landing));
    }

    private function median(values as Array<Float>) as Float {
        // tri par insertion : quelques dizaines de valeurs au plus
        for (var i = 1; i < values.size(); i++) {
            var v = values[i];
            var j = i - 1;
            while (j >= 0 && values[j] > v) {
                values[j + 1] = values[j];
                j--;
            }
            values[j + 1] = v;
        }
        return values[values.size() / 2];
    }

    private function distance(takeoff as Number, landing as Number) as Float {
        var a = nearestLoc(takeoff);
        var b = nearestLoc(landing);
        if (a < 0 || b < 0) { return -1.0f; }
        return haversine(_locLat[a], _locLon[a], _locLat[b], _locLon[b]);
    }

    private function nearestLoc(tMs as Number) as Number {
        var best = -1;
        var bestDt = 2001;
        for (var i = 0; i < _locCount; i++) {
            var dt = (_locT[i] - tMs).abs();
            if (dt < bestDt) { bestDt = dt; best = i; }
        }
        return best;
    }

    private function haversine(lat1 as Double, lon1 as Double, lat2 as Double, lon2 as Double) as Float {
        var p1 = Math.toRadians(lat1);
        var p2 = Math.toRadians(lat2);
        var dp = p2 - p1;
        var dl = Math.toRadians(lon2 - lon1);
        var s1 = Math.sin(dp / 2);
        var s2 = Math.sin(dl / 2);
        var a = s1 * s1 + Math.cos(p1) * Math.cos(p2) * s2 * s2;
        return (2 * 6371000.0 * Math.asin(Math.sqrt(a))).toFloat();
    }
}
