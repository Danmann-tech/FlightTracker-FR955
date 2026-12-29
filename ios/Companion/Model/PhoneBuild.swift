import FlightKit
import Foundation

/// Building trip packs on the phone: built-in world data (Resources/World) plus the published
/// advisory zones (zones.json), which are kept for building offline.
extension AppModel {
    static let defaultZonesURL = "https://danmann-tech.github.io/FlightTracker-FR955/zones.json"

    /// The trip is built with the GitHub workflow (only if a repository and token are set).
    func usesGitHub(_ trip: PlannedTrip) -> Bool {
        (trip.buildOnGitHub ?? false) && !repo.isEmpty && hasToken
    }

    var gitHubConfigured: Bool { !repo.isEmpty && hasToken }

    private var zonesFile: URL { store.rootURL.appendingPathComponent("zones.json") }

    /// The zone list saved on the phone (loaded on first use).
    @discardableResult
    func savedZoneList() -> ZoneList? {
        if zoneList == nil, let d = try? Data(contentsOf: zonesFile) { zoneList = try? ZoneList(data: d) }
        return zoneList
    }

    /// Downloads the zone list if there's a connection; otherwise keeps the saved one.
    /// Returns the list to use and whether it was refreshed just now.
    @discardableResult
    func checkAdvisories() async -> (list: ZoneList?, fresh: Bool) {
        guard let url = URL(string: zonesURL) else { return (savedZoneList(), false) }
        var req = URLRequest(url: url.appending(queryItems: [URLQueryItem(name: "t", value: "\(Int(Date().timeIntervalSince1970))")]))
        req.timeoutInterval = 10
        req.cachePolicy = .reloadIgnoringLocalCacheData
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            let list = try ZoneList(data: data)
            try? data.write(to: zonesFile, options: .atomic)
            zoneList = list
            zonesChecked = Date()
            return (list, true)
        } catch {
            return (savedZoneList(), false)
        }
    }

    private var openAIPFile: URL { store.rootURL.appendingPathComponent("openaip.json") }

    /// OpenAIP restricted, danger and prohibited areas (pack zone entries), downloaded with the
    /// user's key at most once a week and kept for building offline. Empty without a key.
    func restrictedAreas(status: @escaping @MainActor (String) -> Void) async -> (entries: [[String: Any]], note: String?) {
        let key = openAIPKey
        guard !key.isEmpty else { return ([], nil) }
        if openAIPCache == nil, let d = try? Data(contentsOf: openAIPFile) {
            openAIPCache = (try? JSONSerialization.jsonObject(with: d)) as? [[String: Any]]
        }
        let old = openAIPChecked.map { Date().timeIntervalSince($0) > 7 * 86_400 } ?? true
        if old || openAIPCache == nil {
            do {
                let raw = try await OpenAIP.fetchAll(key: key) { page, total in
                    Task { @MainActor in status("Downloading restricted areas · page \(page) of \(total)") }
                }
                let entries = try await Task.detached { () throws -> [[String: Any]] in
                    let items = (try JSONSerialization.jsonObject(with: raw)) as? [[String: Any]] ?? []
                    return OpenAIP.entries(items)
                }.value
                try? JSONSerialization.data(withJSONObject: entries).write(to: openAIPFile, options: .atomic)
                openAIPCache = entries
                openAIPChecked = Date()
            } catch {
                if openAIPCache == nil { return ([], "Restricted areas: \(error.localizedDescription)") }
            }
        }
        return (openAIPCache ?? [], nil)
    }

    /// The built-in world data (loaded once, off the main thread).
    func world() async throws -> WorldData {
        if let w = worldCache { return w }
        guard let dir = Bundle.main.resourceURL else { throw BuildError.download("The app's map data is missing") }
        let w = try await Task.detached(priority: .userInitiated) { try WorldData(folder: dir) }.value
        worldCache = w
        return w
    }

    /// Route points from the trip: origin, waypoints (airport codes or "lat,lon"), destination.
    func routePoints(_ trip: PlannedTrip) throws -> [LatLon] {
        func point(_ s: String) throws -> LatLon {
            let parts = s.split(separator: ",").map { Double($0.trimmingCharacters(in: .whitespaces)) }
            if parts.count == 2, let la = parts[0], let lo = parts[1] { return LatLon(la, lo) }
            guard let a = airports?.find(s) else { throw BuildError.download("Unknown airport \(s)") }
            return a.point
        }
        return try ([trip.origin] + trip.via + [trip.dest]).map(point)
    }

    /// Advisories, then build, then send to the watch. Works without internet (the saved
    /// advisories are used and the screen says how old they are).
    func buildOnPhone(_ trip: PlannedTrip) async {
        jobs[trip.id] = PackJob(step: .build, status: "Checking for new advisories")
        let (list, fresh) = await checkAdvisories()
        let df = DateFormatter(); df.dateFormat = "d MMM"
        let reviewed = list.flatMap { l in
            let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.timeZone = TimeZone(identifier: "UTC")
            return f.date(from: l.date).map { df.string(from: $0) } ?? l.date
        }
        var stale = false
        var note: String
        if let list {
            let age = list.ageDays() ?? 0
            if fresh {
                note = "Flight Tracker list · reviewed \(reviewed ?? list.date)"
            } else {
                let saved = zonesChecked.map { df.string(from: $0) } ?? "earlier"
                note = "No internet: using the list saved \(saved)"
            }
            if age > 30 { stale = true; note += " · \(age) days since review" }
        } else {
            note = "No advisory list saved: no conflict-zone notices"
            stale = true
        }
        let (areas, areaProblem) = await restrictedAreas { [weak self] s in self?.setStatus(trip.id, s) }
        if let p = areaProblem { note += " · " + p }
        jobs[trip.id]?.status = note
        jobs[trip.id]?.step = .download
        jobs[trip.id]?.status = "Building"
        do {
            let w = try await world()
            let pts = try routePoints(trip)
            var opts = PackMaker.Options()
            opts.corridorKm = Double(trip.corridorKm)
            let origin = trip.origin, dest = trip.dest, date = trip.departure, options = opts
            let res = try await Task.detached(priority: .userInitiated) {
                try PackMaker(world: w, options: options).make(origin: origin, dest: dest, points: pts, date: date, zones: list,
                                                               restricted: areas)
            }.value
            note += " · \(res.zoneCount - res.restrictedAreas) on this route"
            try saveDownloaded(trip, res.index, res.parts, res.map, run: nil, onPhone: true, advisoriesNote: note, stale: stale,
                               restricted: openAIPKey.isEmpty ? nil : res.restrictedAreas, leftOut: res.droppedAreas)
            jobs[trip.id]?.status = String(format: "%.1f s", res.seconds)
        } catch {
            jobs[trip.id]?.error = error.localizedDescription
            return
        }
        await sendPack(trip)
        // Then the detailed map, so a slow download never holds up the watch.
        if autoDetailMaps, let t = store.trips.first(where: { $0.id == trip.id }), t.detailMapDone == nil {
            downloadDetailMap(t)
        }
    }
}
