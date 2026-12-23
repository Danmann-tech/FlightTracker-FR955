import Charts
import FlightKit
import MapKit
import Photos
import SwiftUI

// MARK: - List

@MainActor
struct PastTripsSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let past = model.store.past
        Section {
            HStack {
                total("\(past.count)", "flights")
                total(Fmt.thousands(past.reduce(0) { $0 + $1.header.km }), "km")
                total("\(Set(past.flatMap(\.countryNames)).count)", "countries")
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        }
        if !past.isEmpty {
            Section {
                GlobeView(lines: past.map { .init(points: $0.samples.map(\.point), color: .systemYellow) },
                          labels: pastLabels(past),
                          center: past.first?.samples.last?.point ?? LatLon(-25, 135), distance: 3.4)
                    .frame(height: 250)
                    .listRowInsets(EdgeInsets())
            }
        }
        if past.isEmpty {
            Section { Text("Trips arrive here when you choose Save & exit on the watch with the phone nearby.").foregroundStyle(.secondary) }
        }
        let groups = Dictionary(grouping: past) { $0.startDate.formatted(.dateTime.month(.wide).year()) }
        ForEach(groups.keys.sorted { (groups[$0]!.first!.header.start) > (groups[$1]!.first!.header.start) }, id: \.self) { month in
            Section(month) {
                ForEach(groups[month]!) { t in
                    NavigationLink(value: t.id) { PastTripRow(trip: t) }
                }
            }
        }
    }

    private func total(_ v: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(v).font(.title3.bold())
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal, 2)
    }
}

/// One label per place flown to or from (by name, so a return flight doesn't repeat it).
@MainActor
func pastLabels(_ past: [TripRecord]) -> [GlobeView.Label] {
    var out: [GlobeView.Label] = []
    for r in past {
        for (name, p) in [(r.originName, r.samples.first?.point), (r.destName, r.samples.last?.point)] {
            if let p, !name.isEmpty, !out.contains(where: { $0.text == name }) { out.append(.init(point: p, text: name, major: true)) }
        }
    }
    return out
}

@MainActor
struct PastTripRow: View {
    let trip: TripRecord
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(trip.header.origin) → \(trip.header.dest)").font(.headline)
            Text("\(trip.startDate.dayShort) · \(Fmt.hmm(trip.flightSeconds)) · \(Fmt.thousands(trip.header.km)) km")
                .font(.caption).foregroundStyle(.secondary)
            SourceBar(shares: trip.sourceShares).frame(height: 4)
        }
    }
}

/// Share of the flight from watch GPS (green), phone relay (blue) and estimates (orange).
@MainActor
struct SourceBar: View {
    let shares: [(PosSource, Double)]
    var body: some View {
        GeometryReader { g in
            HStack(spacing: 1) {
                ForEach(Array(shares.enumerated()), id: \.offset) { _, s in
                    Rectangle().fill(s.0.color).frame(width: max(2, g.size.width * s.1 - 1))
                }
            }
            .clipShape(Capsule())
        }
    }
}

// MARK: - Overview

@MainActor
struct PastTripView: View {
    @Environment(AppModel.self) private var model
    let id: TripRecord.ID

    var body: some View {
        if let t = model.store.past.first(where: { $0.id == id }) {
            List {
                Section {
                    TripMap(trip: t).frame(height: 230).listRowInsets(EdgeInsets())
                }
                Section {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(t.header.origin) → \(t.header.dest)").font(.title2.bold())
                        Text("\(t.originName) → \(t.destName) · takeoff \(t.takeoffDate.hm) · landing \(t.landingDate.hm)")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                        GridRow {
                            stat(Fmt.hmm(t.flightSeconds), "flight time")
                            stat(Fmt.thousands(t.header.km), "km flown")
                            stat("\(t.header.maxKt)", "max kt")
                        }
                        GridRow {
                            stat(Fmt.thousands(t.header.maxFt), "max ft")
                            stat(Fmt.thousands(t.header.maxCabinFt), "max cabin ft")
                            stat(t.windowSide.map { $0.rawValue.capitalized } ?? "–", t.seat.isEmpty ? "window side" : "seat \(t.seat)")
                        }
                    }
                    HStack(spacing: 12) {
                        ForEach(t.sourceShares, id: \.0) { s in
                            Label("\(s.0.label) \(Int(s.1 * 100))%", systemImage: "circle.fill")
                                .font(.caption2).foregroundStyle(s.0.color)
                        }
                    }
                }
                Section {
                    NavigationLink { TripPhotosView(trip: t) } label: { Label("Photos", systemImage: "photo.on.rectangle") }
                    NavigationLink { CitiesExportView(trip: t) } label: {
                        LabeledContent { Text("\(t.passed.count)") } label: { Label("Cities passed", systemImage: "building.2") }
                    }
                    NavigationLink { TripChartsView(trip: t) } label: { Label("Charts", systemImage: "chart.xyaxis.line") }
                }
            }
            .navigationTitle(t.startDate.dayShort)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ShareLink(item: GPXFile(trip: t), preview: SharePreview("\(t.header.origin)–\(t.header.dest) GPX")) }
        }
    }

    private func stat(_ v: String, _ label: String) -> some View {
        VStack(spacing: 1) {
            Text(v).font(.headline).monospacedDigit()
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 6)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// Apple Maps with the flown track coloured by position source and the planned route dashed.
@MainActor
struct TripMap: View {
    let trip: TripRecord
    var photos: [PhotoPin] = []
    var selected: String? = nil
    var onSelect: ((String) -> Void)? = nil

    var body: some View {
        Map(initialPosition: .rect(rect)) {
            if trip.plannedRoute.count >= 2 {
                MapPolyline(coordinates: trip.plannedRoute.map(\.coordinate))
                    .stroke(.white.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
            }
            ForEach(Array(trip.sourceRuns.enumerated()), id: \.offset) { _, run in
                MapPolyline(coordinates: run.1.map(\.coordinate)).stroke(run.0.color, lineWidth: 4)
            }
            ForEach(photos) { p in
                Annotation("", coordinate: p.point.coordinate) {
                    Text("\(p.number)")
                        .font(.caption2.bold()).foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(p.id == selected ? Color.blue : Color.black.opacity(0.7), in: Circle())
                        .overlay(Circle().stroke(.white, lineWidth: 1.5))
                        .onTapGesture { onSelect?(p.id) }
                }
            }
        }
        .mapStyle(.standard(elevation: .flat, emphasis: .muted))
    }

    private var rect: MKMapRect {
        let pts = (trip.samples.map(\.point) + trip.plannedRoute).map { MKMapPoint($0.coordinate) }
        guard let f = pts.first else { return .world }
        var r = MKMapRect(origin: f, size: MKMapSize(width: 0, height: 0))
        for p in pts { r = r.union(MKMapRect(origin: p, size: MKMapSize(width: 0, height: 0))) }
        return r.insetBy(dx: -r.width * 0.15 - 20000, dy: -r.height * 0.2 - 20000)
    }
}

extension LatLon {
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: Geo.normLon(lon)) }
}

// MARK: - Photos

struct PhotoPin: Identifiable {
    var id: String
    var number: Int
    var date: Date
    var point: LatLon
    var fromPhoto: Bool
}

/// Photos taken between takeoff and landing, placed where they were taken.
/// Read-only; nothing is uploaded.
@MainActor
struct TripPhotosView: View {
    @Environment(AppModel.self) private var model
    let trip: TripRecord
    @State private var assets: [PHAsset] = []
    @State private var pins: [PhotoPin] = []
    @State private var selected: String?
    @State private var denied = false

    var body: some View {
        List {
            Section {
                TripMap(trip: trip, photos: pins, selected: selected) { selected = $0 }
                    .frame(height: 220).listRowInsets(EdgeInsets())
            }
            Section {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                    ForEach(Array(assets.enumerated()), id: \.element.localIdentifier) { i, a in
                        Thumb(asset: a, number: i + 1, selected: a.localIdentifier == selected)
                            .onTapGesture { selected = a.localIdentifier }
                    }
                }
                .listRowInsets(EdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 6))
                if let s = selected, let pin = pins.first(where: { $0.id == s }) { detail(pin) }
            } footer: {
                Text(denied ? "Allow Photos access in the Settings app to see your trip photos."
                     : "Matched by time from your Photos library: only photos taken between takeoff and landing. Nothing is uploaded.")
            }
        }
        .navigationTitle("Photos")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    @ViewBuilder private func detail(_ p: PhotoPin) -> some View {
        let s = trip.position(at: p.date)?.1
        let near = nearest(p)
        VStack(alignment: .leading, spacing: 3) {
            Text("\(p.number). \(near?.0 ?? "Photo") · \(p.date.hm)").font(.headline)
            Text([near.map { "\($0.2.rawValue.capitalized) window · \($0.1) km away" },
                  s.map { "\(Fmt.thousands($0.altFt)) ft" },
                  p.fromPhoto ? nil : "position from the track"].compactMap { $0 }.joined(separator: " · "))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    /// The landmark or city nearest to where the photo was taken, and on which side of the aircraft.
    private func nearest(_ pin: PhotoPin) -> (String, Int, Side)? {
        let places = model.store.trip(origin: trip.header.origin, dest: trip.header.dest).flatMap { model.store.pack(for: $0.id) }?.places
            ?? (model.demoMode ? DemoData.pack?.places ?? [] : [])
        let m = Int(pin.date.timeIntervalSince(trip.startDate) / 60)
        guard let i = trip.samples.indices.min(by: { abs(trip.samples[$0].minute - m) < abs(trip.samples[$1].minute - m) }) else { return nil }
        let a = trip.samples[max(0, i - 1)].point, b = trip.samples[min(trip.samples.count - 1, i + 1)].point
        let trk = Geo.bearing(a, b)
        var best: (String, Int, Side)?
        var bd = 150.0
        for pl in places {
            let d = Geo.distanceKm(pin.point, pl.point)
            if d < bd {
                bd = d
                best = (pl.name, Int(d), Geo.angleDiff(trk, Geo.bearing(pin.point, pl.point)) >= 0 ? .right : .left)
            }
        }
        return best
    }

    private func load() async {
        let st = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard st == .authorized || st == .limited else { denied = true; return }
        let opts = PHFetchOptions()
        opts.predicate = NSPredicate(format: "creationDate >= %@ AND creationDate <= %@",
                                     trip.takeoffDate as NSDate, trip.landingDate as NSDate)
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        let r = PHAsset.fetchAssets(with: .image, options: opts)
        var list: [PHAsset] = []
        r.enumerateObjects { a, _, _ in list.append(a) }
        assets = list
        pins = list.enumerated().compactMap { i, a in
            guard let d = a.creationDate else { return nil }
            if let l = a.location {
                return PhotoPin(id: a.localIdentifier, number: i + 1, date: d,
                                point: LatLon(l.coordinate.latitude, l.coordinate.longitude), fromPhoto: true)
            }
            guard let p = trip.position(at: d) else { return nil }
            return PhotoPin(id: a.localIdentifier, number: i + 1, date: d, point: p.0, fromPhoto: false)
        }
        selected = pins.first?.id
    }
}

@MainActor
struct Thumb: View {
    let asset: PHAsset
    let number: Int
    let selected: Bool
    @State private var image: UIImage?

    var body: some View {
        Color(.tertiarySystemFill)
            .aspectRatio(1, contentMode: .fit)
            .overlay { if let i = image { Image(uiImage: i).resizable().scaledToFill() } }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(alignment: .topLeading) {
                Text("\(number)").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                    .padding(.horizontal, 4).background(.black.opacity(0.6), in: Capsule()).padding(3)
            }
            .overlay { if selected { RoundedRectangle(cornerRadius: 6).stroke(.blue, lineWidth: 2.5) } }
            .task {
                let o = PHImageRequestOptions()
                o.deliveryMode = .opportunistic
                o.isNetworkAccessAllowed = false
                PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 200, height: 200),
                                                      contentMode: .aspectFill, options: o) { img, _ in image = img }
            }
    }
}

// MARK: - Charts

@MainActor
struct TripChartsView: View {
    let trip: TripRecord
    @State private var minute: Int?

    var body: some View {
        let s = trip.samples
        let sel = minute.flatMap { m in s.min { abs($0.minute - m) < abs($1.minute - m) } }
        List {
            if let v = sel {
                Section {
                    Text("\(trip.date(of: v).hm) · \(Fmt.thousands(v.altFt)) ft · cabin \(Fmt.thousands(v.cabinFt)) ft"
                         + (v.heartRate > 0 ? " · \(v.heartRate) bpm" : "") + (v.spo2 > 0 ? " · SpO₂ \(v.spo2)%" : ""))
                        .font(.subheadline.monospacedDigit())
                }
            }
            Section("Altitude · ft") {
                Chart {
                    ForEach(s, id: \.minute) { x in
                        AreaMark(x: .value("min", x.minute), y: .value("ft", x.altFt), series: .value("s", "GPS"))
                            .foregroundStyle(.blue.opacity(0.25))
                        LineMark(x: .value("min", x.minute), y: .value("ft", x.altFt), series: .value("s", "GPS"))
                            .foregroundStyle(.blue)
                        LineMark(x: .value("min", x.minute), y: .value("ft", x.cabinFt), series: .value("s", "Cabin"))
                            .foregroundStyle(.orange)
                    }
                    if let v = sel { RuleMark(x: .value("min", v.minute)).foregroundStyle(.white.opacity(0.5)) }
                }
                .chartForegroundStyleScale(["GPS": Color.blue, "Cabin": Color.orange])
                .frame(height: 150)
                .scrub($minute)
            }
            Section("Heart rate · bpm") {
                Chart {
                    ForEach(s.filter { $0.heartRate > 0 }, id: \.minute) { x in
                        LineMark(x: .value("min", x.minute), y: .value("bpm", x.heartRate)).foregroundStyle(.red)
                    }
                    if let v = sel { RuleMark(x: .value("min", v.minute)).foregroundStyle(.white.opacity(0.5)) }
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .frame(height: 110)
                .scrub($minute)
            }
            Section {
                Chart {
                    ForEach(s.filter { $0.spo2 > 0 }, id: \.minute) { x in
                        PointMark(x: .value("min", x.minute), y: .value("%", x.spo2)).foregroundStyle(.cyan)
                    }
                }
                .chartYScale(domain: 85...100)
                .chartXScale(domain: 0...(s.last?.minute ?? 1))
                .frame(height: 100)
            } header: { Text("Blood oxygen · SpO₂") } footer: {
                Text("For information only. Not a medical measurement. Scrub a chart with a finger to see the values at one moment.")
            }
        }
        .navigationTitle("Charts")
        .navigationBarTitleDisplayMode(.inline)
    }
}

extension View {
    func scrub(_ minute: Binding<Int?>) -> some View {
        chartOverlay { proxy in
            GeometryReader { g in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { v in
                            guard let pf = proxy.plotFrame else { return }
                            let x = v.location.x - g[pf].origin.x
                            if let m: Int = proxy.value(atX: x) { minute.wrappedValue = m }
                        })
            }
        }
    }
}

// MARK: - Cities and export

@MainActor
struct CitiesExportView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let trip: TripRecord
    @State private var confirmDelete = false

    var body: some View {
        List {
            Section("Cities passed") {
                row(trip.originName, "departure · \(trip.takeoffDate.hm)", nil)
                ForEach(trip.passed) { p in
                    row(p.name, "\(p.kind == "c" || p.kind == "C" ? "" : "landmark · ")\(trip.startDate.addingTimeInterval(Double(p.minute * 60)).hm) · \(p.km) km \(p.side.rawValue)",
                        p.side)
                }
                row(trip.destName, "arrival · \(trip.landingDate.hm)", nil)
            }
            Section("Export") {
                ShareLink(item: ShareCardImage(trip: trip), preview: SharePreview("\(trip.header.origin)–\(trip.header.dest)")) {
                    Label("Share card (image)", systemImage: "photo")
                }
                ShareLink(item: GPXFile(trip: trip), preview: SharePreview("GPX track")) {
                    Label("GPX track", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                }
            }
            Section {
                Button("Delete trip", role: .destructive) { confirmDelete = true }
            } footer: {
                Text("Deleting removes the trip from the phone only, not from Garmin Connect.")
            }
        }
        .navigationTitle("Cities passed")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Delete this trip from the phone?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { model.store.deletePast(trip); dismiss() }
        }
    }

    private func row(_ name: String, _ detail: String, _ side: Side?) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(name)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let s = side {
                Text(s.letter).font(.caption.bold())
                    .frame(width: 22, height: 22)
                    .background(s == trip.windowSide ? Color.blue : Color(.tertiarySystemFill), in: Circle())
            }
        }
    }
}

// MARK: - Share items

struct GPXFile: Transferable {
    let trip: TripRecord
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .xml) { item in
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("\(item.trip.header.origin)-\(item.trip.header.dest)-\(item.trip.startDate.formatted(.iso8601.year().month().day())).gpx")
            try GPX.make(item.trip).write(to: url, atomically: true, encoding: .utf8)
            return SentTransferredFile(url)
        }
    }
}

struct ShareCardImage: Transferable {
    let trip: TripRecord
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { item in
            await MainActor.run {
                let r = ImageRenderer(content: ShareCard(trip: item.trip).frame(width: 360, height: 360))
                r.scale = 3
                return r.uiImage?.pngData() ?? Data()
            }
        }
    }
}

/// Image for sharing: route drawn on its own, with the numbers.
@MainActor
struct ShareCard: View {
    let trip: TripRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(trip.header.origin) → \(trip.header.dest)").font(.system(size: 30, weight: .bold))
            Text("\(trip.originName) to \(trip.destName) · \(trip.startDate.formatted(date: .abbreviated, time: .omitted))")
                .font(.subheadline).foregroundStyle(.secondary)
            Canvas { ctx, size in
                let pts = Geo.unwrap(trip.samples.map(\.point) + [])
                guard pts.count >= 2 else { return }
                let lats = pts.map(\.lat), lons = pts.map(\.lon)
                let k = cos(((lats.min()! + lats.max()!) / 2) * .pi / 180)
                let w = max(0.01, (lons.max()! - lons.min()!) * k), h = max(0.01, lats.max()! - lats.min()!)
                let s = min(size.width / w, size.height / h) * 0.85
                func pt(_ p: LatLon) -> CGPoint {
                    CGPoint(x: size.width / 2 + ((p.lon - (lons.min()! + lons.max()!) / 2) * k) * s,
                            y: size.height / 2 - (p.lat - (lats.min()! + lats.max()!) / 2) * s)
                }
                for run in trip.sourceRuns {
                    var path = Path()
                    path.move(to: pt(Geo.unwrap(run.1)[0]))
                    for p in Geo.unwrap(run.1).dropFirst() { path.addLine(to: pt(p)) }
                    ctx.stroke(path, with: .color(run.0.color), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                }
            }
            .frame(maxHeight: .infinity)
            HStack {
                big(Fmt.hmm(trip.flightSeconds), "flight time")
                big(Fmt.thousands(trip.header.km), "km")
                big(Fmt.thousands(trip.header.maxFt), "max ft")
                big("\(trip.passed.count)", "places")
            }
        }
        .padding(20)
        .background(Color(red: 0.07, green: 0.09, blue: 0.12))
        .foregroundStyle(.white)
    }

    private func big(_ v: String, _ l: String) -> some View {
        VStack(alignment: .leading) {
            Text(v).font(.headline)
            Text(l).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
