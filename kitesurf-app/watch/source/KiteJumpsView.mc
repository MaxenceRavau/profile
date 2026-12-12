import Toybox.Graphics;
import Toybox.Lang;
import Toybox.WatchUi;

class KiteJumpsView extends WatchUi.View {
    private var _session as KiteSession;

    public function initialize(session as KiteSession) {
        View.initialize();
        _session = session;
    }

    public function onUpdate(dc as Graphics.Dc) as Void {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var cx = w / 2;
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.clear();
        var center = Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER;

        if (!_session.isRecording()) {
            dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, h * 0.35, Graphics.FONT_MEDIUM, "Kite Jumps", center);
            dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, h * 0.6, Graphics.FONT_SMALL, "START pour\ncommencer", center);
            return;
        }

        // Pastille rouge = enregistrement ; bleue = en l'air
        dc.setColor(_session.isAirborne() ? Graphics.COLOR_BLUE : Graphics.COLOR_RED, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(cx, h * 0.1, 6);

        var last = _session.lastJump;
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.3, Graphics.FONT_NUMBER_HOT,
            last == null ? "--" : (last as Jump).heightM.format("%.1f") + "m", center);
        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.47, Graphics.FONT_XTINY,
            last == null ? "dernier saut" : (last as Jump).hangS.format("%.1f") + " s en l'air", center);

        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(w * 0.3, h * 0.65, Graphics.FONT_MEDIUM, _session.jumpCount.toString(), center);
        dc.drawText(w * 0.7, h * 0.65, Graphics.FONT_MEDIUM, _session.maxHeight.format("%.1f"), center);
        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(w * 0.3, h * 0.76, Graphics.FONT_XTINY, "sauts", center);
        dc.drawText(w * 0.7, h * 0.76, Graphics.FONT_XTINY, "max (m)", center);

        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.88, Graphics.FONT_SMALL, _session.speedKmh.format("%.0f") + " km/h", center);
    }
}
