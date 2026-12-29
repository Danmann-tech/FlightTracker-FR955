import FlightKit
import SwiftUI

/// What the live map draws. All offline: the base map comes with the pack.
struct MapScene {
    var base: BaseMap?
    var route: [LatLon] = []
    var flown: [LatLon] = []
    var zones: [Zone] = []
    var places: [Place] = []
    var aircraft: LatLon?
    var trackDeg: Double = 0
    var aircraftColor: Color = .white
    /// Route estimate: shade the route this far either side of the aircraft (km along the route).
    var uncertaintyKm: Double?
    var highlightZone: String?
    /// Draw downloaded NASA imagery (TileStore) under the outlines.
    var imagery = false
}

/// Simple local projection around a centre point (good for the few hundred km
/// on screen), optionally rotated so the track points up.
struct MapProjection {
    var center: LatLon
    var kmPerPoint: Double
    var rotationDeg: Double
    var size: CGSize

    private var kx: Double { cos(center.lat * .pi / 180) * 111.32 / kmPerPoint }
    private var ky: Double { 111.32 / kmPerPoint }

    func point(_ p: LatLon) -> CGPoint {
        let x = (Geo.nearLon(p.lon, center.lon) - center.lon) * kx
        let y = -(p.lat - center.lat) * ky
        let r = rotationDeg * .pi / 180
        return CGPoint(x: size.width / 2 + x * cos(r) - y * sin(r), y: size.height / 2 + x * sin(r) + y * cos(r))
    }

    /// The point under a screen position.
    func latLon(_ pt: CGPoint) -> LatLon {
        let r = -rotationDeg * .pi / 180
        let x0 = Double(pt.x - size.width / 2), y0 = Double(pt.y - size.height / 2)
        let cr = Foundation.cos(r), sr = Foundation.sin(r)
        let x = x0 * cr - y0 * sr, y = x0 * sr + y0 * cr
        return LatLon(center.lat - y / ky, center.lon + x / kx)
    }

    /// Moves the centre by a screen translation (for panning).
    func moved(by t: CGSize) -> LatLon {
        let r = -rotationDeg * .pi / 180
        let dx = -t.width * cos(r) + t.height * sin(r)
        let dy = -t.width * sin(r) - t.height * cos(r)
        return LatLon(center.lat - dy / ky, center.lon + dx / kx)
    }
}

@MainActor
struct MapCanvas: View {
    let scene: MapScene
    let center: LatLon
    let kmPerPoint: Double
    let rotationDeg: Double

    static let sea = Color(red: 0.086, green: 0.133, blue: 0.18)
    static let land = Color(red: 0.16, green: 0.2, blue: 0.22)

    var body: some View {
        let tick = BlockTick.shared.count   // draws again when sharp imagery has been read
        Canvas { ctx, size in
            _ = tick
            let pr = MapProjection(center: center, kmPerPoint: kmPerPoint, rotationDeg: rotationDeg, size: size)
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Self.sea))
            let photo = scene.imagery && drawTiles(ctx, pr, size)
            if let b = scene.base {
                if !photo { for ring in b.land { ctx.fill(path(ring, pr, closed: true), with: .color(Self.land)) } }
                for ring in b.land { ctx.stroke(path(ring, pr, closed: true), with: .color(.white.opacity(photo ? 0.35 : 0.22)), lineWidth: 0.8) }
                if !photo { for ring in b.lakes { ctx.fill(path(ring, pr, closed: true), with: .color(Self.sea)) } }
                for line in b.rivers { ctx.stroke(path(line, pr), with: .color(Color(red: 0.25, green: 0.45, blue: 0.65)), lineWidth: 1) }
                for line in b.states {
                    ctx.stroke(path(line, pr), with: .color(.white.opacity(0.25)), style: StrokeStyle(lineWidth: 0.8, dash: [4, 3]))
                }
            }
            // Leave out zones on the far side of the world: their outline would wrap across the view.
            let zones = scene.zones.filter { z in z.ring.allSatisfy { abs(Geo.nearLon($0.lon, center.lon) - center.lon) < 150 } }
            for z in zones {
                let p = path(z.ring, pr, closed: true)
                let hot = z.id == scene.highlightZone
                ctx.fill(p, with: .color(.orange.opacity(hot ? 0.28 : 0.16)))
                ctx.stroke(p, with: .color(.orange), lineWidth: hot ? 2 : 1.2)
            }
            if let u = scene.uncertaintyKm, let a = scene.aircraft, scene.route.count >= 2 {
                let along = RouteAlong(Geo.routeLine(scene.route, stepKm: 10))
                let k = along.alongKm(a)
                let seg = stride(from: max(0, k - u), through: min(along.totalKm, k + u), by: 10).map { along.pointAt($0).0 }
                ctx.stroke(path(seg, pr), with: .color(.orange.opacity(0.22)),
                           style: StrokeStyle(lineWidth: max(10, 120 / kmPerPoint), lineCap: .round, lineJoin: .round))
            }
            ctx.stroke(path(Geo.routeLine(scene.route, stepKm: 20), pr), with: .color(.white.opacity(0.7)),
                       style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
            ctx.stroke(path(scene.flown, pr), with: .color(Color(red: 0.0, green: 0.67, blue: 1.0)),
                       style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            drawPlaces(&ctx, pr, size)
            for z in zones where z.isAdvisory || z.id == scene.highlightZone || zones.count < 12 {
                guard let first = z.ring.first else { continue }
                let c = LatLon(z.ring.map(\.lat).reduce(0, +) / Double(z.ring.count),
                               z.ring.map { Geo.nearLon($0.lon, first.lon) }.reduce(0, +) / Double(z.ring.count))
                ctx.draw(Text(z.isAdvisory ? z.id : z.name).font(.caption2.bold()).foregroundColor(.orange), at: pr.point(c))
            }
            if let a = scene.aircraft {
                let p = pr.point(a)
                var plane = ctx
                plane.translateBy(x: p.x, y: p.y)
                plane.rotate(by: .degrees(scene.trackDeg + rotationDeg))
                var tri = Path()
                tri.move(to: CGPoint(x: 0, y: -13))
                tri.addLine(to: CGPoint(x: 9, y: 10))
                tri.addLine(to: CGPoint(x: 0, y: 5))
                tri.addLine(to: CGPoint(x: -9, y: 10))
                tri.closeSubpath()
                plane.fill(tri, with: .color(scene.aircraftColor))
                plane.stroke(tri, with: .color(.black.opacity(0.6)), lineWidth: 1)
            }
        }
    }

    private func path(_ pts: [LatLon], _ pr: MapProjection, closed: Bool = false) -> Path {
        var p = Path()
        guard let first = pts.first else { return p }
        // Keep longitudes continuous along the line itself.
        var prevLon = Geo.nearLon(first.lon, pr.center.lon)
        p.move(to: pr.point(LatLon(first.lat, prevLon)))
        for q in pts.dropFirst() {
            let lon = Geo.nearLon(q.lon, prevLon)
            prevLon = lon
            p.addLine(to: pointUnwrapped(LatLon(q.lat, lon), pr))
        }
        if closed { p.closeSubpath() }
        return p
    }

    /// Projects without moving the longitude next to the centre (the caller unwrapped it).
    private func pointUnwrapped(_ p: LatLon, _ pr: MapProjection) -> CGPoint {
        let kx = cos(pr.center.lat * .pi / 180) * 111.32 / pr.kmPerPoint
        let ky = 111.32 / pr.kmPerPoint
        let x = (p.lon - pr.center.lon) * kx, y = -(p.lat - pr.center.lat) * ky
        let r = pr.rotationDeg * .pi / 180
        return CGPoint(x: pr.size.width / 2 + x * cos(r) - y * sin(r), y: pr.size.height / 2 + x * sin(r) + y * cos(r))
    }

    /// City and landmark labels, skipping ones that would overlap.
    private func drawPlaces(_ ctx: inout GraphicsContext, _ pr: MapProjection, _ size: CGSize) {
        var taken: [CGRect] = []
        let bounds = CGRect(origin: .zero, size: size).insetBy(dx: -20, dy: -20)
        let sorted = scene.places.sorted { ($0.kind == "C" ? 0 : $0.isCity ? 1 : 2) < ($1.kind == "C" ? 0 : $1.isCity ? 1 : 2) }
        var seenRivers = Set<String>()
        for pl in sorted {
            if pl.kind == "r" && !seenRivers.insert(pl.name).inserted { continue }
            let p = pr.point(pl.point)
            guard bounds.contains(p) else { continue }
            let label = Text(pl.name).font(pl.isCity ? .caption.weight(.semibold) : .caption2)
                .foregroundColor(pl.isCity ? .white : pl.kind == "r" || pl.kind == "l" ? Color(red: 0.5, green: 0.75, blue: 1) : Color(white: 0.75))
            let resolved = ctx.resolve(label)
            let s = resolved.measure(in: CGSize(width: 200, height: 40))
            let rect = CGRect(x: p.x + 6, y: p.y - s.height / 2, width: s.width, height: s.height)
            if taken.contains(where: { $0.intersects(rect.insetBy(dx: -3, dy: -2)) }) { continue }
            taken.append(rect)
            if pl.isCity {
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)), with: .color(.white))
            } else if pl.kind == "m" {
                var t = Path()
                t.move(to: CGPoint(x: p.x, y: p.y - 4)); t.addLine(to: CGPoint(x: p.x + 4, y: p.y + 3)); t.addLine(to: CGPoint(x: p.x - 4, y: p.y + 3))
                t.closeSubpath()
                ctx.fill(t, with: .color(Color(white: 0.75)))
            }
            ctx.draw(resolved, in: rect)
        }
    }
}


extension MapCanvas {
    /// Draws the downloaded tiles covering the view, at the zoom that matches the scale; where a
    /// tile is missing, the nearest coarser one stands in. Returns true if anything was drawn.
    func drawTiles(_ ctx: GraphicsContext, _ pr: MapProjection, _ size: CGSize) -> Bool {
        let store = TileStore.shared
        guard !store.isEmpty else { return false }
        let corners = [CGPoint.zero, CGPoint(x: size.width, y: 0), CGPoint(x: 0, y: size.height), CGPoint(x: size.width, y: size.height)].map(pr.latLon)
        // Zoom whose pixels are about the size of a screen point.
        let kmPerPx = { (z: Int) in 40075 * cos(pr.center.lat * .pi / 180) / (256 * Double(1 << z)) }
        var z = 4
        while z < 12 && kmPerPx(z + 1) >= pr.kmPerPoint * 0.7 { z += 1 }
        // Sharp blocks start at zoom 10: use them, drawn at half size, instead of zoom 9.
        if z == 9, corners.contains(where: { c in
            let (x, y) = TileStore.tileXY(c, 10); return store.hasBlock(z: 10, x: Int(x), y: Int(y))
        }) || z == 9 && { let (x, y) = TileStore.tileXY(pr.center, 10); return store.hasBlock(z: 10, x: Int(x), y: Int(y)) }() { z = 10 }
        let layerFor = { (z: Int) in z >= TileStore.airportZooms.lowerBound ? TileStore.Layer.airport : TileStore.Layer.route }
        let n = 1 << z
        let xs = corners.map { (Geo.nearLon($0.lon, pr.center.lon) + 180) / 360 * Double(n) }
        let ys = corners.map { TileStore.tileXY($0, z).1 }
        let x0 = Int(floor(xs.min()!)), x1 = Int(floor(xs.max()!))
        let y0 = max(0, Int(floor(ys.min()!))), y1 = min(n - 1, Int(floor(ys.max()!)))
        guard (x1 - x0 + 1) * (y1 - y0 + 1) <= 240 else { return false }
        var drew = false
        for y in y0...y1 {
            for xu in x0...x1 {
                let x = ((xu % n) + n) % n
                // Corners of this tile on screen (in the route's longitude frame).
                func corner(_ cx: Int, _ cy: Int) -> CGPoint {
                    let p = TileStore.latLon(x: Double(xu + cx), y: Double(y + cy), z: z)
                    return pr.point(LatLon(p.lat, Double(xu + cx) / Double(n) * 360 - 180))
                }
                let tl = corner(0, 0), tr = corner(1, 0), bl = corner(0, 1)
                // Overlap the next tile by about a pixel, or hairlines show when the map is turned.
                let lap = 0.7 / max(1, hypot(tr.x - tl.x, tr.y - tl.y))
                func draw(_ piece: CGImage) {
                    var c = ctx
                    c.concatenate(CGAffineTransform(a: tr.x - tl.x, b: tr.y - tl.y, c: bl.x - tl.x, d: bl.y - tl.y, tx: tl.x, ty: tl.y))
                    c.draw(Image(decorative: piece, scale: 1), in: CGRect(x: 0, y: 0, width: 1 + lap, height: 1 + lap))
                    drew = true
                }
                if let piece = store.blockPiece(z: z, x: x, y: y) { draw(piece); continue }
                // This tile, or the nearest coarser one that is on the phone.
                var zz = z, tx = x, ty = y
                var img: UIImage?
                while zz >= 1 {
                    let layer = layerFor(zz)
                    if let i = store.image(TileStore.Key(layer: layer, z: zz, x: tx, y: ty)) { img = i; break }
                    if zz == TileStore.routeZooms.lowerBound { break }
                    zz -= 1; tx /= 2; ty /= 2
                }
                guard let image = img, let cg = image.cgImage else { continue }
                let d = Double(1 << (z - zz))
                let sub = CGRect(x: Double(x - tx * Int(d)) / d * 256, y: Double(y - ty * Int(d)) / d * 256, width: 256 / d, height: 256 / d)
                guard let piece = cg.cropping(to: sub.integral) else { continue }
                draw(piece)
            }
        }
        if drew {
            ctx.draw(Text(TileStore.credit).font(.system(size: 9)).foregroundColor(.white.opacity(0.8)),
                     at: CGPoint(x: 8, y: size.height - 8), anchor: .bottomLeading)
        }
        return drew
    }
}
