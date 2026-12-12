import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

//! Bouton START : demarre la session, puis l'arrete et l'enregistre.
//! Bouton BACK : quitte l'app seulement si aucune session n'est en cours.
class KiteJumpsDelegate extends WatchUi.BehaviorDelegate {
    private var _session as KiteSession;

    public function initialize(session as KiteSession) {
        BehaviorDelegate.initialize();
        _session = session;
    }

    public function onSelect() as Boolean {
        if (_session.isRecording()) {
            _session.stopAndSave();
        } else {
            _session.start();
        }
        WatchUi.requestUpdate();
        return true;
    }

    public function onBack() as Boolean {
        // true = on avale l'evenement : evite de quitter par erreur en pleine session
        return _session.isRecording();
    }
}
