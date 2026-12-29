import FlightKit
import SwiftUI

/// Full-screen live map that follows the aircraft, offline.
@MainActor
struct LiveMapView: View {
    @Environment(AppModel.self) private var model
    var startRelay: () -> Void

    @State private var kmPerPoint = 1.6
    @State private var zoomStart: Double?
    @State private var following = true
    @State private var northUp = false
    @State private var manualCenter: LatLon?
    @State private var dragStart: LatLon?
    @State private var base: (UUID?, BaseMap)?
    @State private var sheetOpen = true
    @State private var globe = false

    var body: some View {
        let trip = model.store.current ?? model.store.upcoming.first
        let pack = trip.flatMap { model.store.pack(for: $0.id) } ?? (model.demoMode ? DemoData.pack : nil)
        let live = model.livePosition
        GeometryReader { geo in
            let center = following ? (live?.point ?? routeMid(pack)) : (manualCenter ?? live?.point ?? routeMid(pack))
            let rot = northUp || live == nil ? 0 : -(live?.trackDeg ?? 0)
            ZStack(alignment: .top) {
                if globe {
                    GlobeView(lines: globeLines(pack) + GlobeView.zoneLines(zones(pack)), dots: pack.map { [$0.route.first!, $0.route.last!] } ?? [],
                              labels: globeLabels(pack) + GlobeView.zoneLabels(zones(pack)),
                              plane: live.map { ($0.point, $0.trackDeg) }, center: live?.point ?? routeMid(pack),
                              time: Date(), distance: 3.0, onZoomedIn: { globe = false })
                        .ignoresSafeArea(edges: .top)
                } else {
                    MapCanvas(scene: scene(pack, live), center: center, kmPerPoint: kmPerPoint, rotationDeg: rot)
                        .ignoresSafeArea(edges: .top)
                        .gesture(pan(center, rot, geo.size).simultaneously(with: zoom))
                }
                Picker("View", selection: $globe) {
                    Text("Globe").tag(true)
                    Text("Map").tag(false)
                }
                .pickerStyle(.segmented)
                .frame(width: 170)
                .padding(.top, 8)
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 6) {
                        SourceChip(live: live)
                        if model.zoneList == nil && (pack == nil || pack?.date == "none") && !model.demoMode {
                            Label("No advisory data", systemImage: "exclamationmark.triangle.fill")
                                .font(.caption.weight(.semibold)).foregroundStyle(.orange)
                                .padding(.horizontal, 10).padding(.vertical, 7)
                                .background(.ultraThinMaterial, in: Capsule())
                        }
                    }
                    Spacer()
                    VStack(spacing: 6) {
                        mapButton(following ? "location.north.line.fill" : "location.north.line") {
                            following = true; manualCenter = nil
                        }
                        mapButton(northUp ? "n.circle.fill" : "n.circle") { northUp.toggle() }
                        mapButton("plus") { kmPerPoint = max(0.05, kmPerPoint / 1.6) }
                        mapButton("minus") { kmPerPoint = min(60, kmPerPoint * 1.6) }
                    }
                }
                .padding(.horizontal, 12).padding(.top, 8)
                VStack {
                    Spacer()
                    InfoSheet(trip: trip, pack: pack, live: live, open: $sheetOpen, startRelay: startRelay)
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .task { if model.savedZoneList() == nil { await model.checkAdvisories() } }
        .task(id: trip?.id) {
            if let d = pack?.mapData, let m = try? BaseMap(data: d) { base = (trip?.id, m) } else { base = nil }
            if let p = pack { kmPerPoint = max(0.6, min(8, Geo.lengthKm(p.route) / 600)) }
        }
    }

    private func zones(_ p: Pack?) -> [Zone] { ZoneList.toShow(pack: p?.zones ?? [], list: model.zoneList) }

    /// Planned route dashed, the track flown so far solid.
    private func globeLines(_ p: Pack?) -> [GlobeView.Line] {
        var out: [GlobeView.Line] = []
        if let r = p?.route { out.append(.init(points: r, color: .white, dashed: true)) }
        if model.flown.count >= 2 { out.append(.init(points: model.flown, color: .systemBlue)) }
        return out
    }

    /// The two airports and the biggest cities along the route (the pack lists them by size).
    private func globeLabels(_ p: Pack?) -> [GlobeView.Label] {
        guard let p, p.route.count >= 2 else { return [] }
        let name = { (code: String) in model.airports?.find(code)?.shortName ?? code }
        var out: [GlobeView.Label] = [.init(point: p.route.first!, text: name(p.origin), major: true),
                                      .init(point: p.route.last!, text: name(p.dest), major: true)]
        for c in p.cities.prefix(14) where !out.contains(where: { Geo.distanceKm($0.point, c.point) < 150 }) {
            out.append(.init(point: c.point, text: c.name))
        }
        return out
    }

    private func routeMid(_ p: Pack?) -> LatLon {
        guard let r = p?.route, r.count >= 2 else { return LatLon(-35.3, 149.2) }
        return RouteAlong(r).pointAt(RouteAlong(r).totalKm / 2).0
    }

    private func scene(_ pack: Pack?, _ live: LivePosition?) -> MapScene {
        var s = MapScene()
        s.imagery = true
        s.base = base?.1
        if let p = pack {
            s.route = p.route
            s.places = p.places
        }
        s.zones = zones(pack)
        s.flown = model.flown
        if let l = live {
            s.aircraft = l.point
            s.trackDeg = l.trackDeg
            s.aircraftColor = l.source.isEstimate ? .orange : .white
            if l.source == .route { s.uncertaintyKm = 150 } else if l.source == .deadReckoning { s.uncertaintyKm = 30 }
            s.highlightZone = ZoneAhead.find(zones: s.zones, from: l.point, trackDeg: l.trackDeg, gsMps: l.gsMps)?.zone.id
        }
        return s
    }

    private func pan(_ center: LatLon, _ rot: Double, _ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { v in
                if dragStart == nil { dragStart = center; following = false }
                let pr = MapProjection(center: dragStart!, kmPerPoint: kmPerPoint, rotationDeg: rot, size: size)
                manualCenter = pr.moved(by: v.translation)
            }
            .onEnded { _ in dragStart = nil }
    }

    private var zoom: some Gesture {
        MagnificationGesture()
            .onChanged { v in
                if zoomStart == nil { zoomStart = kmPerPoint }
                kmPerPoint = max(0.2, min(60, zoomStart! / v))
            }
            .onEnded { _ in zoomStart = nil }
    }

    private func mapButton(_ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 15, weight: .bold))
                .frame(width: 36, height: 36)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 9))
        }
    }
}

@MainActor
struct SourceChip: View {
    let live: LivePosition?
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(live?.source.color ?? .gray).frame(width: 8, height: 8)
            if let l = live {
                Text(l.source.label + (l.accuracyM.map { " ±\($0) m" } ?? ""))
            } else {
                Text("No position yet")
            }
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(.ultraThinMaterial, in: Capsule())
    }
}

/// The pull-up sheet: the same numbers as the watch pages.
@MainActor
struct InfoSheet: View {
    @Environment(AppModel.self) private var model
    let trip: PlannedTrip?
    let pack: Pack?
    let live: LivePosition?
    @Binding var open: Bool
    var startRelay: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Capsule().fill(Color.gray).frame(width: 36, height: 4).frame(maxWidth: .infinity)
                .onTapGesture { withAnimation { open.toggle() } }
            if let l = live, l.source == .route {
                estimateCard
            } else if let z = zoneAhead {
                zoneCard(z)
            }
            if open { details }
        }
        .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal, 6).padding(.bottom, 6)
        .gesture(DragGesture().onEnded { v in withAnimation { open = v.translation.height < 0 } })
    }

    private var zoneAhead: ZoneAhead? {
        guard let l = live else { return nil }
        return ZoneAhead.find(zones: ZoneList.toShow(pack: pack?.zones ?? [], list: model.zoneList), from: l.point, trackDeg: l.trackDeg, gsMps: l.gsMps)
    }

    @ViewBuilder private var details: some View {
        let toGo = kmToGo
        HStack {
            Text(trip?.route ?? (pack.map { "\($0.origin) → \($0.dest)" } ?? "No trip")).font(.headline)
            Spacer()
            if let eta { Text("ETA \(eta)").font(.subheadline).foregroundStyle(.secondary) }
        }
        HStack {
            stat(live?.altFt.map { Fmt.thousands(Int($0)) } ?? "–", "ft GPS")
            stat(live.map { "\(Int($0.gsMps * Geo.ktPerMps))" } ?? "–", "kt")
            stat(toGo.map { Fmt.thousands($0) } ?? "–", "km to go")
        }
        if let n = nextCity {
            HStack {
                Text("Next city").foregroundStyle(.secondary)
                Text(n.name).bold()
                Spacer()
                Text("\(n.min) min · \(n.side.rawValue) side").foregroundStyle(.secondary)
            }
            .font(.subheadline)
        }
    }

    private var estimateCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Position is an estimate · about ±150 km").font(.subheadline.bold()).foregroundStyle(.orange)
            Text("Neither the watch nor the phone has GPS. The estimate assumes typical airliner speeds along the planned route.")
                .font(.caption).foregroundStyle(.secondary)
            if !model.relay.isOn {
                Button { startRelay() } label: { Label("Start phone GPS relay", systemImage: "location.fill").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    private func zoneCard(_ z: ZoneAhead) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(z.inside ? "Inside zone" : "Zone ahead · \(z.minutes) min").font(.subheadline.bold()).foregroundStyle(.orange)
                Spacer()
                if !z.inside { Text("\(z.km) km").font(.subheadline).foregroundStyle(.secondary) }
            }
            Text(z.zone.title).font(.subheadline)
            Text("\(z.zone.isAdvisory ? z.zone.name + " · " : "")\(z.zone.band)" + (z.minutesInside.map { " · inside for about \($0) min" } ?? ""))
                .font(.caption).foregroundStyle(.secondary)
            Text("Advisory data \(advisoryDate(z.zone)) · information only").font(.caption2).foregroundStyle(.secondary)
        }
    }

    /// The review date of the data this zone came from: the pack, or the saved list.
    private func advisoryDate(_ z: Zone) -> String {
        if let p = pack, p.zones.contains(where: { $0.id == z.id }) { return p.date }
        return model.zoneList?.date ?? ""
    }

    private var kmToGo: Int? {
        guard let p = pack, let l = live else { return nil }
        let a = RouteAlong(Geo.routeLine(p.route, stepKm: 25))
        return Int(max(0, a.totalKm - a.alongKm(l.point)))
    }

    private var eta: String? {
        guard let km = kmToGo, let l = live, l.gsMps > 25, let p = pack else { return nil }
        let t = Date().addingTimeInterval(Double(km) * 1000 / l.gsMps)
        var f = Date.FormatStyle.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)
        f.timeZone = TimeZone(secondsFromGMT: p.destOffsetMin * 60) ?? .current
        return t.formatted(f) + " · " + Fmt.duration(Int(t.timeIntervalSinceNow))
    }

    private var nextCity: (name: String, min: Int, side: Side)? {
        guard let p = pack, let l = live, l.gsMps > 25 else { return nil }
        var best: (String, Int, Side)?
        var bestT = Double.infinity
        for c in p.cities {
            let d = Geo.distanceKm(l.point, c.point)
            let rel = Geo.angleDiff(l.trackDeg, Geo.bearing(l.point, c.point))
            guard d < 400, abs(rel) < 75 else { continue }
            let t = d * cos(rel * .pi / 180) * 1000 / l.gsMps
            if t < bestT { bestT = t; best = (c.name, Int(t / 60), rel >= 0 ? .right : .left) }
        }
        return best.map { (name: $0.0, min: $0.1, side: $0.2) }
    }

    private func stat(_ v: String, _ label: String) -> some View {
        VStack(spacing: 1) {
            Text(v).font(.headline).monospacedDigit()
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8))
    }
}
