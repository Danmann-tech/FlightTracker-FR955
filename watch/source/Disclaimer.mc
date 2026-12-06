import Toybox.Application.Storage;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

// Disclaimer (store/disclaimer.md): shown on first launch until accepted, and
// under Menu › About. Pages 1–2 are the aviation warning required by the
// Connect IQ App Review Guidelines (section 1b), word for word.
const DISCLAIMER_KEY = "disclaimerOk";

function disclaimerAccepted() as Boolean {
    return Storage.getValue(DISCLAIMER_KEY) == true;
}

function disclaimerPages() as Array<Array<String> > {
    return [
        ["WARNING: The app is", "intended only as an", "in-flight aid and should", "not be used as a primary", "information source."],
        ["If the app contains a", "barometric altimeter, it", "will not function in a", "pressurized aircraft and", "should not be used in a", "pressurized aircraft."],
        ["Here the barometer shows", "CABIN altitude only.", "Airspace notices come only", "from your zone pack: they", "may be incomplete or old", "and say nothing about", "the safety of your flight."],
        ["Heart rate and SpO2 are", "for information only,", "not medical advice.", "Not affiliated with Garmin,", "EASA, the FAA or airlines."]
    ] as Array<Array<String> >;
}

class DisclaimerView extends WatchUi.View {
    var page as Number = 0;
    var firstRun as Boolean;

    function initialize(first as Boolean) {
        View.initialize();
        firstRun = first;
    }

    function onUpdate(dc as Dc) as Void {
        var pages = disclaimerPages();
        var lines = pages[page];
        Ui.clear(dc);
        Ui.center(dc, 40, Graphics.FONT_XTINY, page < 2 ? Ui.O : Ui.G,
                  (page < 2 ? "IMPORTANT" : "ABOUT") + " · " + (page + 1) + "/" + pages.size());
        var lh = 23;
        var y0 = 130 - (lines.size() * lh) / 2 + 14;
        for (var i = 0; i < lines.size(); i++) {
            Ui.center(dc, y0 + i * lh, Graphics.FONT_XTINY, Ui.W, lines[i]);
        }
        var last = page == pages.size() - 1;
        if (last) {
            Ui.center(dc, 232, Graphics.FONT_XTINY, 0x55FF55, firstRun ? "START: I understand" : "START: close");
            Ui.hint(dc, Ui.BTN_START, 0x55FF55);
        } else {
            Ui.center(dc, 232, Graphics.FONT_XTINY, Ui.G, "DOWN: next");
        }
    }
}

class DisclaimerDelegate extends WatchUi.BehaviorDelegate {
    hidden var _v as DisclaimerView;

    function initialize(v as DisclaimerView) {
        BehaviorDelegate.initialize();
        _v = v;
    }

    function onNextPage() as Boolean {
        if (_v.page < disclaimerPages().size() - 1) {
            _v.page++;
            WatchUi.requestUpdate();
        }
        return true;
    }

    function onPreviousPage() as Boolean {
        if (_v.page > 0) {
            _v.page--;
            WatchUi.requestUpdate();
        }
        return true;
    }

    // START: next page, or accept / close on the last one.
    function onSelect() as Boolean {
        if (_v.page < disclaimerPages().size() - 1) {
            return onNextPage();
        }
        if (_v.firstRun) {
            Storage.setValue(DISCLAIMER_KEY, true);
            WatchUi.switchToView(new SetupView(), new SetupDelegate(), WatchUi.SLIDE_LEFT);
        } else {
            WatchUi.popView(WatchUi.SLIDE_DOWN);
        }
        return true;
    }

    // BACK: on first run this leaves the app (nothing was accepted).
    function onBack() as Boolean {
        if (_v.firstRun) {
            System.exit();
        }
        WatchUi.popView(WatchUi.SLIDE_DOWN);
        return true;
    }

    function onMenu() as Boolean {
        return true;
    }
}

function pushAbout() as Void {
    var v = new DisclaimerView(false);
    WatchUi.pushView(v, new DisclaimerDelegate(v), WatchUi.SLIDE_UP);
}
