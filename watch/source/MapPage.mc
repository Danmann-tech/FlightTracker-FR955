import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Position;
import Toybox.WatchUi;

// Optional page (setting "mapPage", off by default): the watch's own map
// with the route, flown path, zone outlines and markers on top.
// The map API has lines but no filled areas, so zones are closed outlines.
// Static (MAP_MODE_PREVIEW), so our page buttons keep working.
class MapPageView extends WatchUi.MapView {
    hidden var _version as Number = -1;

    // BACK switches between the fixed view and browse mode, where the watch's
    // own map controls pan and zoom (as in Garmin's MapSample).
    function isBrowsing() as Boolean {
        return getMapMode() == WatchUi.MAP_MODE_BROWSE;
    }

    function toggleBrowse() as Void {
        setMapMode(isBrowsing() ? WatchUi.MAP_MODE_PREVIEW : WatchUi.MAP_MODE_BROWSE);
    }

    function initialize() {
        MapView.initialize();
        setMapMode(WatchUi.MAP_MODE_PREVIEW);
        setScreenVisibleArea(0, 70, 260, 260);
        // The visible area must be set before the view is first shown.
        rebuild();
    }

    hidden function loc(lat as Numeric, lon as Numeric) as Position.Location {
        return new Position.Location({:latitude => lat.toDouble(),
                                      :longitude => Geo.normLon(lon.toDouble()), :format => :degrees});
    }

    hidden function line(pts as Array<Float>, color as Number, width as Number, close as Boolean) as WatchUi.MapPolyline {
        var p = new WatchUi.MapPolyline();
        p.setColor(color);
        p.setWidth(width);
        for (var i = 0; i + 1 < pts.size(); i += 2) {
            p.addLocation(loc(pts[i], pts[i + 1]));
        }
        if (close && pts.size() >= 2) { p.addLocation(loc(pts[0], pts[1])); }
        return p;
    }

    hidden function rebuild() as Void {
        var s = getApp().state;
        clear();
        var r = s.routePts;
        if (r.size() < 4) {
            // No route yet: show the area around the current position.
            setMapVisibleArea(loc(s.posLat + 5, s.posLon - 5), loc(s.posLat - 5, s.posLon + 5));
            return;
        }
        var minLat = 90.0, maxLat = -90.0, minLon = 1000.0, maxLon = -1000.0;
        for (var i = 0; i < r.size(); i += 2) {
            if (r[i] < minLat) { minLat = r[i]; }
            if (r[i] > maxLat) { maxLat = r[i]; }
            if (r[i + 1] < minLon) { minLon = r[i + 1]; }
            if (r[i + 1] > maxLon) { maxLon = r[i + 1]; }
        }
        setMapVisibleArea(loc(maxLat + 1, minLon - 1), loc(minLat - 1, maxLon + 1));
        for (var z = 0; z < s.zonePolys.size(); z++) {
            var zp = s.zonePolys[z];
            var deg = new [zp.size()] as Array<Float>;
            for (var i = 0; i < zp.size(); i++) { deg[i] = zp[i] / 1000.0; }
            setPolyline(line(deg, Ui.O, 3, true));
        }
        setPolyline(line(r, Graphics.COLOR_WHITE, 2, false));
        setPolyline(line(s.flownPts, Ui.B, 4, false));
        var n = r.size();
        setMapMarker([new WatchUi.MapMarker(loc(r[0], r[1])), new WatchUi.MapMarker(loc(r[n - 2], r[n - 1])),
                      new WatchUi.MapMarker(loc(s.posLat, s.posLon))]);
        _version = getApp().projVersion;
    }

    function onShow() as Void {
        if (_version != getApp().projVersion) { rebuild(); }
    }

    function onUpdate(dc as Dc) as Void {
        MapView.onUpdate(dc);
        var s = getApp().state;
        dc.setColor(Ui.K, Ui.K);
        dc.fillRectangle(0, 0, 260, 70);
        var browsing = isBrowsing();
        Ui.center(dc, 38, Graphics.FONT_XTINY, Ui.G, browsing ? "MAP · BROWSE" : "MAP · TO " + s.dest);
        if (browsing) {
            dc.setColor(Ui.K, Ui.K);
            dc.fillRectangle(60, 216, 140, 30);
            Ui.center(dc, 238, Graphics.FONT_XTINY, Ui.W, "BACK: done");
        }
        Ui.center(dc, 62, Graphics.FONT_TINY, s.estimated ? Ui.O : Ui.W,
                  Ui.hhmm(s.timeLeftS) + " · " + Ui.thousands(s.distLeftKm.toNumber()) + " km");
    }
}
