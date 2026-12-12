import Toybox.Application;
import Toybox.Lang;
import Toybox.WatchUi;

class KiteJumpsApp extends Application.AppBase {
    private var _session as KiteSession;

    public function initialize() {
        AppBase.initialize();
        _session = new KiteSession();
    }

    public function onStop(state as Dictionary?) as Void {
        // Si l'app est quittee en cours de session, on sauvegarde quand meme.
        if (_session.isRecording()) {
            _session.stopAndSave();
        }
    }

    public function getInitialView() as [WatchUi.Views] or [WatchUi.Views, WatchUi.InputDelegates] {
        var view = new KiteJumpsView(_session);
        return [view, new KiteJumpsDelegate(_session)];
    }
}
