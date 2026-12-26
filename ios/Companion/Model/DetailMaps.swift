import FlightKit
import Foundation

/// Detailed map imagery per trip (TileStore): download after the pack is sent, keep for the
/// flight, delete a week after departure.
extension AppModel {
    static let detailCorridorKm = 400.0

    func tileKeys(_ trip: PlannedTrip) -> [TileStore.Key] {
        let route = ([trip.origin] + trip.via + [trip.dest]).joined(separator: " ")   // follows edits to the trip
        if let k = tileKeyCache[route] { return k }
        guard let pts = try? routePoints(trip) else { return [] }
        let k = TileStore.tiles(route: pts, corridorKm: Self.detailCorridorKm, airports: [pts.first!, pts.last!])
        tileKeyCache[route] = k
        return k
    }

    /// Tiles on the phone and needed for this trip.
    func detailMapCounts(_ trip: PlannedTrip) -> (have: Int, need: Int) {
        let k = tileKeys(trip)
        return (k.filter { TileStore.shared.has($0) }.count, k.count)
    }

    /// Rough size before downloading: route tiles average about 6 KB (much of it ocean),
    /// Landsat airport tiles about 12 KB.
    func detailMapEstimateMB(_ trip: PlannedTrip) -> Double {
        let k = tileKeys(trip)
        let air = k.filter { $0.layer == .airport }.count
        return (Double(k.count - air) * 6 + Double(air) * 12) / 1024
    }

    /// Starts (or continues) the download. iOS carries on with it while the app is closed.
    func downloadDetailMap(_ trip: PlannedTrip) {
        guard mapJobs[trip.id] == nil else { return }
        mapsWanted.insert(trip.id)
        mapTries[trip.id] = 0
        fetchMissingTiles(trip)
    }

    private func fetchMissingTiles(_ trip: PlannedTrip) {
        let keys = tileKeys(trip)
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
        let missing = tileKeys(trip).contains { !TileStore.shared.has($0) }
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
            banner = "Detailed map: some tiles couldn't be downloaded. Tap Finish downloading to try again."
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

    /// Deletes this trip's tiles that no other upcoming trip uses.
    func deleteDetailMap(_ trip: PlannedTrip) {
        let others = Set(store.trips.filter { $0.id != trip.id && ($0.detailMapDone != nil || mapsWanted.contains($0.id)) }.flatMap { tileKeys($0) })
        TileStore.shared.delete(tileKeys(trip).filter { !others.contains($0) })
        if var t = store.trips.first(where: { $0.id == trip.id }) { t.detailMapDone = nil; store.upsert(t) }
    }

    /// Called at launch: removes detailed maps of trips that departed over a week ago.
    func cleanUpDetailMaps() {
        for t in store.trips where t.detailMapDone != nil && t.departure < Date().addingTimeInterval(-7 * 86_400) {
            deleteDetailMap(t)
        }
    }
}
