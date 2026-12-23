import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;

// Colours and drawing helpers shared by all screens. Coordinates follow the
// mock-up: y values are text *baselines* on the 260 x 260 screen.
module Ui {
    const W = 0xFFFFFF;
    const G = 0xAAAAAA;  // labels, secondary units
    const D = 0x555555;  // rules, empty fix bars
    const K = 0x000000;
    const B = 0x00AAFF;  // phase, "left area"
    const O = 0xFFAA00;  // zones, estimated values
    const GR = 0x55FF55; // phone GPS, source in use

    // Button hint angles, counter-clockwise from 3 o'clock (fr955 simulator layout).
    const BTN_START = 48;
    const BTN_BACK = -44;

    // Draw text with its baseline at y.
    function text(dc as Dc, x as Numeric, y as Numeric, font as FontType, color as Number,
                  s as String, justify as Number) as Void {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, y - Graphics.getFontAscent(font), font, s, justify);
    }

    function center(dc as Dc, y as Numeric, font as FontType, color as Number, s as String) as Void {
        text(dc, 130, y, font, color, s, Graphics.TEXT_JUSTIFY_CENTER);
    }

    function clear(dc as Dc) as Void {
        dc.setColor(K, K);
        dc.clear();
    }

    // Four signal bars; n filled. Bottom edge at yb.
    function bars(dc as Dc, x as Number, yb as Number, n as Number, color as Number) as Void {
        for (var i = 0; i < 4; i++) {
            var h = 6 + i * 3;
            dc.setColor(i < n ? color : D, Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(x + i * 8, yb - h, 5, h);
        }
    }

    // Short arc on the bezel next to a physical button.
    function hint(dc as Dc, angle as Number, color as Number) as Void {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(5);
        dc.drawArc(130, 130, 127, Graphics.ARC_COUNTER_CLOCKWISE, angle - 9, angle + 9);
        dc.setPenWidth(1);
    }

    // Small degree sign drawn as a ring (number fonts have no "°" glyph).
    function degree(dc as Dc, x as Number, yTop as Number, color as Number) as Void {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(3);
        dc.drawCircle(x, yTop, 5);
        dc.setPenWidth(1);
    }

    // 37000 -> "37,000"
    function thousands(n as Number) as String {
        var neg = n < 0;
        if (neg) { n = -n; }
        var s = n.toString();
        var out = "";
        var len = s.length();
        for (var i = 0; i < len; i++) {
            if (i > 0 && (len - i) % 3 == 0) { out += ","; }
            out += s.substring(i, i + 1);
        }
        return neg ? "-" + out : out;
    }

    // 22320 s -> "6:12"
    function hhmm(secs as Number) as String {
        var m = secs / 60;
        return (m / 60).toString() + ":" + (m % 60).format("%02d");
    }

    // Plane chevron pointing along trackDeg (true), centred at x, y.
    // Small phone glyph, 9 x 14 px, top-left at (x, y).
    function phone(dc as Dc, x as Number, y as Number, color as Number) as Void {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(2);
        dc.drawRoundedRectangle(x, y, 9, 14, 2);
        dc.setPenWidth(1);
        dc.drawLine(x + 3, y + 11, x + 6, y + 11);
    }

    function plane(dc as Dc, x as Number, y as Number, trackDeg as Float, color as Number) as Void {
        var a = Math.toRadians(trackDeg);
        var s = Math.sin(a);
        var c = Math.cos(a);
        var pts = [[0, -10], [7, 7], [0, 3], [-7, 7]];
        var poly = new [4];
        for (var i = 0; i < 4; i++) {
            var px = pts[i][0];
            var py = pts[i][1];
            poly[i] = [x + px * c - py * s, y + px * s + py * c];
        }
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.fillPolygon(poly);
    }
}
