import FlightKit
import Foundation

/// Detailed map imagery per trip (TileStore): download after the pack is sent, keep for the
/// flight, delete a week after departure.
extension AppModel {
    static let detailCorridorKm = 400.0

    func tileKeys(_ trip: PlannedTrip) -> [TileStore.Key] {
        if let k = tileKeyCache[trip.id] { return k }
        guard let pts = try? routePoints(trip) else { return [] }
        let k = TileStore.tiles(route: pts, corridorKm: Self.detailCorridorKm, airports: [pts.first!, pts.last!])
        tileKeyCache[trip.id] = k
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

    func downloadDetailMap(_ trip: PlannedTrip) async {
        guard tileDownloads[trip.id] == nil else { return }
        let keys = tileKeys(trip)
        let dl = TileDownload()
        tileDownloads[trip.id] = dl
        mapJobs[trip.id] = (0, 0)
        let ok = await dl.run(keys, cellular: mapsOnCellular) { [weak self] d, t in self?.mapJobs[trip.id] = (d, t) }
        tileDownloads[trip.id] = nil
        mapJobs[trip.id] = nil
        if ok, var t = store.trips.first(where: { $0.id == trip.id }) {
            t.detailMapDone = Date()
            store.upsert(t)
        } else if !ok {
            banner = mapsOnCellular ? "Detailed map: download stopped. Try again on Wi-Fi."
                                    : "Detailed map: download stopped. Connect to Wi-Fi, or allow mobile data in Settings › Maps."
        }
    }

    func cancelDetailMap(_ trip: PlannedTrip) { tileDownloads[trip.id]?.cancel() }

    /// Deletes this trip's tiles that no other upcoming trip uses.
    func deleteDetailMap(_ trip: PlannedTrip) {
        let others = Set(store.trips.filter { $0.id != trip.id && $0.detailMapDone != nil }.flatMap { tileKeys($0) })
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
