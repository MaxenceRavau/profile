// Enregistrement d'une session de kite : GPS, accelerometre 25 Hz,
// barometre 5 Hz, detection des sauts en direct et ecriture dans le FIT.
//
// Le fichier FIT produit contient, en plus des donnees Garmin standard :
//  * les donnees brutes de l'accelerometre (SensorLogger) ;
//  * par seconde : "accel_mag" (25 valeurs, milli-g) et "baro_raw" (5 valeurs, Pa),
//    pour pouvoir rejouer et ameliorer l'algorithme hors ligne ;
//  * par saut : hauteur, temps en l'air, distance, numero du saut ;
//  * en fin de session : nombre de sauts, saut max, moyenne, temps en l'air max.

import Toybox.Activity;
import Toybox.ActivityRecording;
import Toybox.Attention;
import Toybox.FitContributor;
import Toybox.Lang;
import Toybox.Math;
import Toybox.Position;
import Toybox.Sensor;
import Toybox.SensorLogging;
import Toybox.System;
import Toybox.Timer;
import Toybox.WatchUi;

class KiteSession {
    private const ACCEL_HZ = 25;
    private const BARO_PERIOD_MS = 200;   // 5 Hz
    private const BARO_PER_RECORD = 5;

    private var _session as ActivityRecording.Session?;
    private var _logger as SensorLogging.SensorLogger?;
    private var _detector as JumpDetector;
    private var _baroTimer as Timer.Timer?;
    private var _startTimer as Number = 0;

    // Champs FIT
    private var _fAccel as FitContributor.Field?;
    private var _fBaro as FitContributor.Field?;
    private var _fJumpHeight as FitContributor.Field?;
    private var _fJumpHang as FitContributor.Field?;
    private var _fJumpDist as FitContributor.Field?;
    private var _fJumpCount as FitContributor.Field?;
    private var _fSessCount as FitContributor.Field?;
    private var _fSessMax as FitContributor.Field?;
    private var _fSessAvg as FitContributor.Field?;
    private var _fSessMaxHang as FitContributor.Field?;

    private var _baroBuf as Array<Float>;
    private var _baroIdx as Number = 0;
    private var _clearJumpAt as Number = -1;

    // Stats affichees
    public var jumpCount as Number = 0;
    public var maxHeight as Float = 0.0f;
    public var maxHang as Float = 0.0f;
    public var totalHeight as Float = 0.0f;
    public var lastJump as Jump?;
    public var speedKmh as Float = 0.0f;

    public function initialize() {
        _detector = new JumpDetector();
        _baroBuf = new Array<Float>[BARO_PER_RECORD];
        for (var i = 0; i < BARO_PER_RECORD; i++) { _baroBuf[i] = 0.0f; }
    }

    public function isRecording() as Boolean {
        return _session != null && _session.isRecording();
    }

    public function isAirborne() as Boolean {
        return _detector.isAirborne();
    }

    public function start() as Void {
        _startTimer = System.getTimer();
        try {
            _logger = new SensorLogging.SensorLogger({:accelerometer => {:enabled => true}});
        } catch (e) {
            _logger = null;  // pas grave : on garde nos propres champs accel_mag
        }
        var opts = {:name => "Kite Jumps", :sport => Activity.SPORT_KITESURFING};
        if (_logger != null) { opts[:sensorLogger] = _logger; }
        _session = ActivityRecording.createSession(opts);
        createFields(_session as ActivityRecording.Session);

        Position.enableLocationEvents(Position.LOCATION_CONTINUOUS, method(:onPosition));
        Sensor.registerSensorDataListener(method(:onAccel),
            {:period => 1, :accelerometer => {:enabled => true, :sampleRate => ACCEL_HZ}});
        _baroTimer = new Timer.Timer();
        (_baroTimer as Timer.Timer).start(method(:onBaroTick), BARO_PERIOD_MS, true);

        (_session as ActivityRecording.Session).start();
    }

    public function stopAndSave() as Void {
        Sensor.unregisterSensorDataListener();
        Position.enableLocationEvents(Position.LOCATION_DISABLE, method(:onPosition));
        if (_baroTimer != null) { (_baroTimer as Timer.Timer).stop(); }
        if (_session != null) {
            var s = _session as ActivityRecording.Session;
            s.stop();
            s.save();
        }
        _session = null;
        _logger = null;
    }

    private function now() as Number {
        return System.getTimer() - _startTimer;
    }

    private function createFields(s as ActivityRecording.Session) as Void {
        var rec = FitContributor.MESG_TYPE_RECORD;
        var ses = FitContributor.MESG_TYPE_SESSION;
        _fAccel = s.createField("accel_mag", 0, FitContributor.DATA_TYPE_UINT16,
            {:mesgType => rec, :count => ACCEL_HZ, :units => "mg"});
        _fBaro = s.createField("baro_raw", 1, FitContributor.DATA_TYPE_FLOAT,
            {:mesgType => rec, :count => BARO_PER_RECORD, :units => "Pa"});
        _fJumpHeight = s.createField("jump_height", 2, FitContributor.DATA_TYPE_FLOAT,
            {:mesgType => rec, :units => "m"});
        _fJumpHang = s.createField("jump_hangtime", 3, FitContributor.DATA_TYPE_FLOAT,
            {:mesgType => rec, :units => "s"});
        _fJumpDist = s.createField("jump_distance", 4, FitContributor.DATA_TYPE_FLOAT,
            {:mesgType => rec, :units => "m"});
        _fJumpCount = s.createField("jump_index", 5, FitContributor.DATA_TYPE_UINT16,
            {:mesgType => rec});
        _fSessCount = s.createField("jumps", 6, FitContributor.DATA_TYPE_UINT16,
            {:mesgType => ses});
        _fSessMax = s.createField("max_jump_height", 7, FitContributor.DATA_TYPE_FLOAT,
            {:mesgType => ses, :units => "m"});
        _fSessAvg = s.createField("avg_jump_height", 8, FitContributor.DATA_TYPE_FLOAT,
            {:mesgType => ses, :units => "m"});
        _fSessMaxHang = s.createField("max_hangtime", 9, FitContributor.DATA_TYPE_FLOAT,
            {:mesgType => ses, :units => "s"});
        clearJumpFields();
        (_fJumpCount as FitContributor.Field).setData(0);
        (_fSessCount as FitContributor.Field).setData(0);
        (_fSessMax as FitContributor.Field).setData(0.0f);
        (_fSessAvg as FitContributor.Field).setData(0.0f);
        (_fSessMaxHang as FitContributor.Field).setData(0.0f);
    }

    private function clearJumpFields() as Void {
        (_fJumpHeight as FitContributor.Field).setData(0.0f);
        (_fJumpHang as FitContributor.Field).setData(0.0f);
        (_fJumpDist as FitContributor.Field).setData(0.0f);
    }

    // ---- callbacks capteurs ------------------------------------------------

    public function onPosition(info as Position.Info) as Void {
        if (info.position != null) {
            var deg = (info.position as Position.Location).toDegrees();
            _detector.addLocation(now(), deg[0].toDouble(), deg[1].toDouble());
        }
        if (info.speed != null) {
            speedKmh = (info.speed as Float) * 3.6f;
        }
    }

    public function onBaroTick() as Void {
        var info = Activity.getActivityInfo();
        var pa = null;
        if (info != null && info has :rawAmbientPressure) {
            pa = info.rawAmbientPressure;
        }
        if (pa == null) {
            pa = Sensor.getInfo().pressure;
        }
        if (pa != null) {
            var p = (pa as Float).toFloat();
            _detector.addPressure(now(), p);
            _baroBuf[_baroIdx] = p;
            _baroIdx = (_baroIdx + 1) % BARO_PER_RECORD;
            if (_baroIdx == 0 && _fBaro != null) {
                (_fBaro as FitContributor.Field).setData(_baroBuf);
            }
        }
    }

    public function onAccel(data as Sensor.SensorData) as Void {
        var acc = data.accelerometerData;
        if (acc == null) { return; }
        var xs = acc.x;
        var ys = acc.y;
        var zs = acc.z;
        var n = xs.size();
        var end = now();
        var mags = new Array<Number>[ACCEL_HZ];
        for (var i = 0; i < ACCEL_HZ; i++) { mags[i] = 0; }
        for (var i = 0; i < n; i++) {
            var t = end - ((n - 1 - i) * 1000) / ACCEL_HZ;
            var x = xs[i];
            var y = ys[i];
            var z = zs[i];
            if (i < ACCEL_HZ) {
                var mg = Math.sqrt(x * x + y * y + z * z).toNumber();
                mags[i] = mg > 65534 ? 65534 : mg;
            }
            var jump = _detector.addAccel(t, x, y, z);
            if (jump != null) { onJump(jump); }
        }
        if (_fAccel != null) { (_fAccel as FitContributor.Field).setData(mags); }

        if (_clearJumpAt >= 0 && end >= _clearJumpAt) {
            clearJumpFields();
            _clearJumpAt = -1;
        }
        WatchUi.requestUpdate();
    }

    private function onJump(j as Jump) as Void {
        jumpCount++;
        totalHeight += j.heightM;
        if (j.heightM > maxHeight) { maxHeight = j.heightM; }
        if (j.hangS > maxHang) { maxHang = j.hangS; }
        lastJump = j;

        (_fJumpHeight as FitContributor.Field).setData(j.heightM);
        (_fJumpHang as FitContributor.Field).setData(j.hangS);
        (_fJumpDist as FitContributor.Field).setData(j.distanceM < 0 ? 0.0f : j.distanceM);
        (_fJumpCount as FitContributor.Field).setData(jumpCount);
        (_fSessCount as FitContributor.Field).setData(jumpCount);
        (_fSessMax as FitContributor.Field).setData(maxHeight);
        (_fSessAvg as FitContributor.Field).setData(totalHeight / jumpCount);
        (_fSessMaxHang as FitContributor.Field).setData(maxHang);
        _clearJumpAt = now() + 1500;  // garde la valeur ~1 enregistrement

        if (Attention has :vibrate) {
            Attention.vibrate([new Attention.VibeProfile(80, 400)]);
        }
    }
}
