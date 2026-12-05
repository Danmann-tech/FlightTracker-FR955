import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

// Debug builds only: open a given screen at launch, for simulator screenshots.
// 0 = normal start. Release builds always start normally.
const DEBUG_SCREEN = 0;

// Debug builds only: fetch the pack from here instead of the URL setting
// (the simulator can reach http://localhost). Empty = use the setting.
const DEBUG_PACK_URL = "";

(:debug)
function debugPackUrl() as String { return DEBUG_PACK_URL; }

(:release)
function debugPackUrl() as String { return ""; }

(:debug)
function debugInitialView(app as FlightApp) as [WatchUi.Views, WatchUi.InputDelegates]? {
    var s = app.state;
    System.println("debug screen " + DEBUG_SCREEN);
    if (DEBUG_SCREEN != 0) {
        s.fillDemoTracking();
        if (!s.hasPack) { s.fillDemoPack(); app.projVersion++; }
    }
    switch (DEBUG_SCREEN) {
        case 1: return [new MainView(), new PageDelegate(0)];
        case 2: s.estimated = true; s.secsSinceFix = 134; return [new MainView(), new PageDelegate(0)];
        case 3: return [new NextZoneView(), new PageDelegate(1)];
        case 4: s.nzInside = true; s.nzMinutes = 14; s.nzKm = 112; return [new NextZoneView(), new PageDelegate(1)];
        case 5: return [new TrackView(), new PageDelegate(2)];
        case 6: return [new AlertView(demoAlert(ALERT_AHEAD, 30, 240)), new AlertDelegate()];
        case 7: return [new AlertView(demoAlert(ALERT_ENTRY, 48, 0)), new AlertDelegate()];
        case 8: return [new AlertView(demoAlert(ALERT_EXIT, 72, 0)), new AlertDelegate()];
        case 9: return [new AlertView(demoAlert(ALERT_GPS_LOST, 0, 0)), new AlertDelegate()];
        case 10: s.downloading = true; return [new SetupView(), new SetupDelegate()];
        case 11: s.nzValid = false; return [new NextZoneView(), new PageDelegate(1)];
        case 13: return [new MapPageView(), new PageDelegate(3)];
        case 14: app.tracking = true; app.recorder.start(); System.println("recording " + app.recorder.isRecording()); return [new MainView(), new PageDelegate(0)];
        case 15: app.startDownload(); return [new SetupView(), new SetupDelegate()];
        case 12: s.hasPack = false; s.lastError = "Phone not connected (-104)"; s.fixQuality = 2; return [new SetupView(), new SetupDelegate()];
    }
    return null;
}

(:release)
function debugInitialView(app as FlightApp) as [WatchUi.Views, WatchUi.InputDelegates]? {
    return null;
}
