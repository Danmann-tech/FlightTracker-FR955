import FlightKit
import Foundation
import UIKit

/// Detailed map imagery per trip (TileStore): download after the pack is sent, keep for the
/// flight, delete a week after departure.
extension AppModel {
    static let detailCorridorKm = 400.0

    private func routeKey(_ trip: PlannedTrip) -> String {
        ([trip.origin] + trip.via + [trip.dest]).joined(separator: " ")   // follows edits to the trip
    }

    /// The standard map's tiles.
    func standardKeys(_ trip: PlannedTrip) -> [TileStore.Key] {
        let route = routeKey(trip)
        if let k = tileKeyCache[route] { return k }
        guard let pts = try? routePoints(trip) else { return [] }
        let k = TileStore.tiles(route: pts, corridorKm: Self.detailCorridorKm, airports: [pts.first!, pts.last!])
        tileKeyCache[route] = k
        return k
    }

    /// The blocks along the route for a sharp map, worked out on first use (up to a few seconds
    /// for a long route, off the main thread).
    @discardableResult
    func sharpBlocks(_ trip: PlannedTrip) async -> [TileMath.Block] {
        let route = routeKey(trip)
        if let b = blockCache[route] { return b }
        if let job = blockJobs[route] { return await job.value }
        guard let pts = try? routePoints(trip) else { return [] }
        let airport = standardKeys(trip).filter { $0.layer == .airport }.map { TileMath.Tile(airport: true, z: $0.z, x: $0.x, y: $0.y) }
        let job = Task.detached(priority: .userInitiated) {
            TileMath.sharpBlocks(route: pts, km: TileStore.sharpKm, land: TileStore.land, airportTiles: airport)
        }
        blockJobs[route] = job
        let b = await job.value
        blockCache[route] = b
        blockJobs[route] = nil
        return b
    }

    /// The same, if already worked out.
    func sharpBlocksIfKnown(_ trip: PlannedTrip) -> [TileMath.Block]? { blockCache[routeKey(trip)] }

    static func keys(_ blocks: [TileMath.Block]) -> [TileStore.Key] {
        blocks.map { TileStore.Key(layer: .sharp, z: TileMath.blockZoom, x: $0.x, y: $0.y) }
    }

    /// Everything the trip's chosen map needs, standard map first, then in flying order.
    func tileKeys(_ trip: PlannedTrip) async -> [TileStore.Key] {
        let std = standardKeys(trip)
        return trip.sharpMap == true ? std + Self.keys(await sharpBlocks(trip)) : std
    }

    func count(_ k: [TileStore.Key]) -> (have: Int, need: Int) {
        (k.filter { TileStore.shared.has($0) }.count, k.count)
    }

    /// Rough size before downloading: route tiles average about 6 KB (much of it ocean),
    /// Landsat airport tiles about 12 KB.
    func standardMapEstimateMB(_ trip: PlannedTrip) -> Double {
        let k = standardKeys(trip)
        let air = k.filter { $0.layer == .airport }.count
        return (Double(k.count - air) * 6 + Double(air) * 12) / 1024
    }

    /// Chooses the map detail for a trip; new trips start with the same choice.
    func setSharpMap(_ on: Bool, for trip: PlannedTrip) {
        sharpMaps = on
        guard var t = store.trips.first(where: { $0.id == trip.id }) else { return }
        t.sharpMap = on
        store.upsert(t)
    }

    /// Starts (or continues) the download. iOS carries on with it while the app is closed.
    func downloadDetailMap(_ trip: PlannedTrip) {
        guard mapJobs[trip.id] == nil else { return }
        mapsWanted.insert(trip.id)
        mapTries[trip.id] = 0
        fetchMissingTiles(trip)
    }

    private func fetchMissingTiles(_ trip: PlannedTrip) {
        if mapJobs[trip.id] == nil { mapJobs[trip.id] = (0, 0) }   // shows progress while the list is worked out
        Task {
            // Leaving the app right after tapping Download: finish handing the list to iOS.
            let bg = UIApplication.shared.beginBackgroundTask(withName: "Map list")
            defer { UIApplication.shared.endBackgroundTask(bg) }
            let keys = await tileKeys(trip)
            guard mapsWanted.contains(trip.id) else { return }     // stopped meanwhile
            fetch(keys, trip)
        }
    }

    private func fetch(_ keys: [TileStore.Key], _ trip: PlannedTrip) {
        let missing = keys.filter { !TileStore.shared.has($0) }
        guard !missing.isEmpty else { finishDetailMap(trip, complete: !keys.isEmpty); return }
        mapJobs[trip.id] = (keys.count - missing.count, keys.count)
        TileDownloader.shared.enqueue(missing, trip: trip.id, cellular: mapsOnCellular)
    }

    /// Called at launch: connects to downloads iOS kept running, and restarts any that were cut off.
    func resumeDetailMaps() {
        TileDownloader.shared.onProgress = { [weak self] id, left in self?.detailMapProgress(id, left: left) }
        TileDownloader.shared.onNetwork = { [weak self] ok, cheap in self?.mapNetwork = (ok, cheap) }
        for id in mapsWanted {
            if let t = store.trips.first(where: { $0.id == id }) {
                mapTries[id] = 0
                fetchMissingTiles(t)
            } else {
                mapsWanted.remove(id)
                TileDownloader.shared.cancel(trip: id)
            }
        }
    }

    private func detailMapProgress(_ id: UUID, left: Int) {
        guard mapsWanted.contains(id), let job = mapJobs[id], let trip = store.trips.first(where: { $0.id == id }) else { return }
        guard left == 0 else { mapJobs[id] = (max(0, job.total - left), job.total); return }
        // Everything has been tried; go again for tiles that failed, up to three times.
        let keys = standardKeys(trip) + (trip.sharpMap == true ? Self.keys(blockCache[routeKey(trip)] ?? []) : [])
        let missing = keys.contains { !TileStore.shared.has($0) }
        if missing && mapTries[id, default: 0] < 3 {
            mapTries[id, default: 0] += 1
            fetchMissingTiles(trip)
        } else {
            finishDetailMap(trip, complete: !missing)
        }
    }

    private func finishDetailMap(_ trip: PlannedTrip, complete: Bool) {
        mapsWanted.remove(trip.id)
        mapJobs[trip.id] = nil
        if complete, var t = store.trips.first(where: { $0.id == trip.id }) {
            t.detailMapDone = Date()
            store.upsert(t)
        } else if !complete {
            banner = "Detailed map: some images couldn't be downloaded. Tap Finish downloading to try again."
        }
    }

    /// Mobile data was switched on or off: running downloads keep the old rule, so replace them.
    func restartDetailMaps() {
        for id in mapsWanted {
            TileDownloader.shared.cancel(trip: id) { [weak self] in
                guard let self, self.mapsWanted.contains(id), let t = self.store.trips.first(where: { $0.id == id }) else { return }
                self.fetchMissingTiles(t)
            }
        }
    }

    /// Why a running download isn't moving, if the connection is the reason.
    var detailMapWaiting: String? {
        if !mapNetwork.connected { return "Waiting for a connection" }
        return !mapNetwork.cheap && !mapsOnCellular ? "Waiting for Wi-Fi (mobile data is off in Settings › Detailed maps)" : nil
    }

    func cancelDetailMap(_ trip: PlannedTrip) {
        mapsWanted.remove(trip.id)
        mapJobs[trip.id] = nil
        TileDownloader.shared.cancel(trip: trip.id)
    }

    /// Deletes this trip's imagery (or only the sharp part) that no other upcoming trip uses.
    func deleteDetailMap(_ trip: PlannedTrip, sharpOnly: Bool = false) {
        if var t = store.trips.first(where: { $0.id == trip.id }) {
            if sharpOnly { t.sharpMap = false; sharpMaps = false } else { t.detailMapDone = nil }
            store.upsert(t)
        }
        Task {
            var others = Set<TileStore.Key>()
            for t in store.trips where t.id != trip.id && (t.detailMapDone != nil || mapsWanted.contains(t.id)) {
                others.formUnion(await tileKeys(t))
            }
            let mine = Self.keys(await sharpBlocks(trip)) + (sharpOnly ? [] : standardKeys(trip))
            TileStore.shared.delete(mine.filter { !others.contains($0) })
            tilesChanged += 1
        }
    }

    /// Called at launch: removes detailed maps of trips that departed over a week ago, and
    /// imagery no trip needs any more.
    func cleanUpDetailMaps() {
        let old = Date().addingTimeInterval(-7 * 86_400)
        for var t in store.trips where t.detailMapDone != nil && t.departure < old {
            t.detailMapDone = nil
            store.upsert(t)
        }
        guard !TileStore.shared.isEmpty else { return }
        Task {
            var keep = Set<String>()
            for t in store.trips where t.departure >= old || mapsWanted.contains(t.id) {
                let k = await tileKeys(t)
                guard !k.isEmpty, t.sharpMap != true || k.contains(where: { $0.layer == .sharp }) else { return }   // route unknown: delete nothing
                keep.formUnion(k.map(\.path))
            }
            // Trips may have been added or changed while the lists were worked out.
            for t in store.trips where mapsWanted.contains(t.id) { keep.formUnion((await tileKeys(t)).map(\.path)) }
            TileStore.shared.prune(keep: keep)
            tilesChanged += 1
        }
    }
}
