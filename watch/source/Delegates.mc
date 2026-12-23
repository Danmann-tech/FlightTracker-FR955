import Toybox.Application.Properties;
import Toybox.Attention;
import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

// Buttons (fr955): START = onSelect, BACK = onBack, UP = onPreviousPage,
// hold UP = onMenu, DOWN = onNextPage. Touch maps to the same calls.

class SetupDelegate extends WatchUi.BehaviorDelegate {
    function initialize() { BehaviorDelegate.initialize(); }

    function onSelect() as Boolean {
        if (getApp().state.downloading) { return true; }
        getApp().startTracking();
        return true;
    }

    function onBack() as Boolean {
        var s = getApp().state;
        if (s.downloading) {
            getApp().cancelDownload();
            return true;
        }
        return false;  // exits the app
    }

    function onMenu() as Boolean {
        pushMainMenu();
        return true;
    }
}

class PageDelegate extends WatchUi.BehaviorDelegate {
    hidden var _page as Number;

    function initialize(page as Number) {
        BehaviorDelegate.initialize();
        _page = page;
    }

    // While the map is browsing, UP/DOWN belong to the map's own controls.
    function onNextPage() as Boolean {
        if (mapBrowsing()) { return false; }
        getApp().showPage(_page + 1, WatchUi.SLIDE_UP);
        return true;
    }

    function onPreviousPage() as Boolean {
        if (mapBrowsing()) { return false; }
        getApp().showPage(_page - 1, WatchUi.SLIDE_DOWN);
        return true;
    }

    // START: pause, then show Resume / Save / Discard.
    function onSelect() as Boolean {
        getApp().setPaused(true);
        pushPauseMenu();
        return true;
    }

    // BACK: on the track page, zoom (whole route / nearby); on the map page,
    // browse mode on/off; elsewhere a lap marker. Never exits while tracking.
    function onBack() as Boolean {
        var v = getApp().viewAt(_page);
        if (v instanceof TrackView) {
            (v as TrackView).toggleZoom();
            WatchUi.requestUpdate();
            return true;
        }
        if (v instanceof MapPageView) {
            (v as MapPageView).toggleBrowse();
            WatchUi.requestUpdate();
            return true;
        }
        getApp().lap();
        return true;
    }

    hidden function mapBrowsing() as Boolean {
        var v = getApp().viewAt(_page);
        return (v instanceof MapPageView) && (v as MapPageView).isBrowsing();
    }

    function onMenu() as Boolean {
        pushMainMenu();
        return true;
    }
}

class AlertDelegate extends WatchUi.BehaviorDelegate {
    function initialize() { BehaviorDelegate.initialize(); }

    function onBack() as Boolean {
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
        return true;
    }

    // START only dismisses; it never pauses while an alert is showing.
    function onSelect() as Boolean {
        return onBack();
    }

    function onNextPage() as Boolean {
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
        getApp().showPage(getApp().page + 1, WatchUi.SLIDE_UP);
        return true;
    }

    function onPreviousPage() as Boolean {
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
        getApp().showPage(getApp().page - 1, WatchUi.SLIDE_DOWN);
        return true;
    }

    function onMenu() as Boolean {
        return true;
    }
}

// One alert = one vibration pulse (Forerunners can't play patterns).
function showAlert(a as AlertInfo) as Void {
    debugLog("ALERT " + ["ahead", "entry", "exit", "gps-lost"][a.kind as Number] + " " + a.id + " min=" + a.minutes);
    if (Attention has :vibrate) {
        Attention.vibrate([new Attention.VibeProfile(100, 800)]);
    }
    WatchUi.pushView(new AlertView(a), new AlertDelegate(), WatchUi.SLIDE_IMMEDIATE);
}

// ---------------------------------------------------------------- Menus
function pushMainMenu() as Void {
    var s = getApp().state;
    var m = new WatchUi.Menu2({:title => "Menu"});
    if (getApp().tracking) {
        m.addItem(new WatchUi.MenuItem("Resume", null, :resume, {}));
    }
    var ph = getApp().phone.linked();
    m.addItem(new WatchUi.MenuItem("Pack from phone",
        ph ? (s.hasPack ? "Last: " + s.packDate + " · " + s.zoneCount + " zones" : "Phone app connected")
           : "Open the phone app", :phonePack, {}));
    m.addItem(new WatchUi.MenuItem(s.relayOn ? "Stop phone GPS" : "Phone GPS relay",
        !ph ? "Phone app not open" : s.relayOn ? "On" + (s.source == SRC_PHONE ? " · ±" + s.phoneAccM + " m" : "") : "Off",
        :relay, {}));
    m.addItem(new WatchUi.MenuItem("Position source", sourceModeName(getApp().tracker.mode), :source, {}));
    m.addItem(new WatchUi.MenuItem("Download zones",
        s.hasPack ? "Last: " + s.packDate + " · " + s.zoneCount : "No pack yet", :download, {}));
    m.addItem(new WatchUi.MenuItem("Zone list", null, :zones, {}));
    m.addItem(new WatchUi.ToggleMenuItem("Alerts", {:enabled => "On", :disabled => "Off"},
        :alerts, getApp().alertsOn, {}));
    m.addItem(new WatchUi.MenuItem("About", "Disclaimer, data", :about, {}));
    addDebugItems(m);
    if (getApp().tracking) {
        m.addItem(new WatchUi.MenuItem("Save & exit", null, :save, {}));
    }
    WatchUi.pushView(m, new MainMenuDelegate(), WatchUi.SLIDE_UP);
}

(:debug)
function addDebugItems(m as WatchUi.Menu2) as Void {
    m.addItem(new WatchUi.MenuItem("Demo: alert 30 min", null, :demo30, {}));
    m.addItem(new WatchUi.MenuItem("Demo: alert 10 min", null, :demo10, {}));
    m.addItem(new WatchUi.MenuItem("Demo: entry", null, :demoEntry, {}));
    m.addItem(new WatchUi.MenuItem("Demo: exit", null, :demoExit, {}));
    m.addItem(new WatchUi.MenuItem("Demo: GPS lost", null, :demoGps, {}));
    m.addItem(new WatchUi.MenuItem("Demo: toggle GPS est.", null, :demoEst, {}));
    m.addItem(new WatchUi.MenuItem("Demo: toggle inside", null, :demoInside, {}));
}

(:release)
function addDebugItems(m as WatchUi.Menu2) as Void {
}

function demoAlert(kind as AlertKind, minutes as Number, km as Number) as AlertInfo {
    var a = new AlertInfo(kind);
    a.source = "EASA";
    a.id = "CZIB-XXXX";
    a.name = "FIR XXXX";
    a.band = "all levels";
    a.minutes = minutes;
    a.km = km;
    a.dataDate = getApp().state.packDate;
    a.trackDeg = 87;
    a.gsKt = 480;
    a.lastFixS = 45;
    return a;
}

class MainMenuDelegate extends WatchUi.Menu2InputDelegate {
    function initialize() { Menu2InputDelegate.initialize(); }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        var app = getApp();
        if (id == :alerts) {
            app.alertsOn = (item as WatchUi.ToggleMenuItem).isEnabled();
            return;
        }
        WatchUi.popView(WatchUi.SLIDE_DOWN);
        if (id == :download) {
            app.startDownload();
        } else if (id == :phonePack) {
            app.phone.requestPack();
        } else if (id == :relay) {
            app.phone.requestRelay(!app.state.relayOn);
        } else if (id == :zones) {
            pushZoneList();
        } else if (id == :source) {
            pushSourceMenu();
        } else if (id == :about) {
            pushAbout();
        } else if (id == :save) {
            app.saveAndExit();
        } else if (id == :demo30) {
            showAlert(demoAlert(ALERT_AHEAD, 30, 240));
        } else if (id == :demo10) {
            showAlert(demoAlert(ALERT_AHEAD, 10, 80));
        } else if (id == :demoEntry) {
            showAlert(demoAlert(ALERT_ENTRY, 48, 0));
        } else if (id == :demoExit) {
            showAlert(demoAlert(ALERT_EXIT, 72, 0));
        } else if (id == :demoGps) {
            showAlert(demoAlert(ALERT_GPS_LOST, 0, 0));
        } else if (id == :demoEst) {
            app.state.estimated = !app.state.estimated;
            app.state.secsSinceFix = 134;
        } else if (id == :demoInside) {
            app.state.nzInside = !app.state.nzInside;
            app.state.nzMinutes = app.state.nzInside ? 14 : 22;
            app.state.nzKm = app.state.nzInside ? 112 : 176;
        }
    }
}

function sourceModeName(mode as Number) as String {
    return mode == MODE_WATCH_FIRST ? "Watch first" : mode == MODE_PHONE_FIRST ? "Phone first" : "Best fix";
}

// Position source: how the watch chooses between its own GPS and the phone's.
function pushSourceMenu() as Void {
    var t = getApp().tracker;
    var m = new WatchUi.Menu2({:title => "Position source"});
    m.addItem(new WatchUi.MenuItem("Best fix", (t.mode == MODE_BEST ? "In use · " : "") + "the more accurate", MODE_BEST, {}));
    m.addItem(new WatchUi.MenuItem("Watch first", (t.mode == MODE_WATCH_FIRST ? "In use · " : "") + "phone if no fix", MODE_WATCH_FIRST, {}));
    m.addItem(new WatchUi.MenuItem("Phone first", (t.mode == MODE_PHONE_FIRST ? "In use · " : "") + "when it sends", MODE_PHONE_FIRST, {}));
    m.addItem(new WatchUi.ToggleMenuItem("Pause watch GPS", {:enabled => "While phone is better", :disabled => "Off"},
        :pause, t.pauseWatchGps, {}));
    WatchUi.pushView(m, new SourceMenuDelegate(), WatchUi.SLIDE_LEFT);
}

class SourceMenuDelegate extends WatchUi.Menu2InputDelegate {
    function initialize() { Menu2InputDelegate.initialize(); }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var t = getApp().tracker;
        var id = item.getId();
        if (id == :pause) {
            t.pauseWatchGps = (item as WatchUi.ToggleMenuItem).isEnabled();
            Properties.setValue("pauseWatchGps", t.pauseWatchGps);
            return;
        }
        if (id instanceof Number) {
            t.mode = id as Number;
            Properties.setValue("posSource", t.mode);
            WatchUi.showToast(sourceModeName(t.mode), null);
        }
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
    }
}

// Read-only list of the zones in the pack (one entry per id).
function pushZoneList() as Void {
    var pk = getApp().pack;
    if (!pk.loaded || pk.zones.size() == 0) {
        WatchUi.showToast(pk.loaded ? "Pack has no zones" : "No zone pack", null);
        return;
    }
    var m = new WatchUi.Menu2({:title => "Zones · " + pk.date});
    var seen = [] as Array<String>;
    for (var i = 0; i < pk.zones.size(); i++) {
        var z = pk.zones[i];
        if (seen.indexOf(z.id) >= 0) { continue; }
        seen.add(z.id);
        var label = z.type == ZONE_ADVISORY ? z.source + " " + z.id : z.name;
        m.addItem(new WatchUi.MenuItem(label, z.name + " · " + z.band(), i, {}));
    }
    WatchUi.pushView(m, new ZoneListDelegate(), WatchUi.SLIDE_UP);
}

class ZoneListDelegate extends WatchUi.Menu2InputDelegate {
    function initialize() { Menu2InputDelegate.initialize(); }
    function onSelect(item as WatchUi.MenuItem) as Void {
    }
}

function pushPauseMenu() as Void {
    var m = new WatchUi.Menu2({:title => "Paused"});
    m.addItem(new WatchUi.MenuItem("Resume", null, :resume, {}));
    m.addItem(new WatchUi.MenuItem("Save", null, :save, {}));
    m.addItem(new WatchUi.MenuItem("Discard", null, :discard, {}));
    WatchUi.pushView(m, new PauseMenuDelegate(), WatchUi.SLIDE_UP);
}

class PauseMenuDelegate extends WatchUi.Menu2InputDelegate {
    function initialize() { Menu2InputDelegate.initialize(); }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == :resume) {
            getApp().setPaused(false);
            WatchUi.popView(WatchUi.SLIDE_DOWN);
        } else if (id == :save) {
            getApp().saveAndExit();
        } else if (id == :discard) {
            WatchUi.pushView(new WatchUi.Confirmation("Discard activity?"),
                             new DiscardDelegate(), WatchUi.SLIDE_IMMEDIATE);
        }
    }

    // BACK on the pause menu = resume.
    function onBack() as Void {
        getApp().setPaused(false);
        WatchUi.popView(WatchUi.SLIDE_DOWN);
    }
}

class DiscardDelegate extends WatchUi.ConfirmationDelegate {
    function initialize() { ConfirmationDelegate.initialize(); }

    function onResponse(response as WatchUi.Confirm) as Boolean {
        if (response == WatchUi.CONFIRM_YES) {
            getApp().discardAndExit();
        }
        return true;
    }
}
