import FlightKit
import SwiftUI

/// Build and send: GitHub build, download, sending to the watch, watch confirms.
@MainActor
struct TripDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let tripId: UUID
    @State private var editing = false
    @State private var confirmDelete = false

    var body: some View {
        if let trip = model.store.trips.first(where: { $0.id == tripId }) {
            content(trip)
        } else {
            Text("Trip deleted").foregroundStyle(.secondary)
        }
    }

    private func content(_ trip: PlannedTrip) -> some View {
        let job = model.jobs[trip.id]
        let busy = job != nil && job?.error == nil && job?.step != .done && !(job?.step == .send && job?.status == "Saved on the phone")
        let route = model.store.pack(for: trip.id)?.route ?? ((try? model.routePoints(trip)).map { Geo.routeLine($0, stepKm: 100) } ?? [])
        let zones = ZoneList.toShow(pack: model.store.pack(for: trip.id)?.zones ?? [], list: model.zoneList)
        return List {
            if route.count >= 2 {
                Section {
                    GlobeView(lines: [.init(points: route, color: .systemBlue)] + GlobeView.zoneLines(zones), dots: [route.first!, route.last!],
                              labels: [.init(point: route.first!, text: model.airports?.find(trip.origin)?.shortName ?? trip.origin, major: true),
                                       .init(point: route.last!, text: model.airports?.find(trip.dest)?.shortName ?? trip.dest, major: true)] + GlobeView.zoneLabels(zones),
                              center: RouteAlong(route).pointAt(RouteAlong(route).totalKm / 2).0, time: trip.departure,
                              distance: max(2.4, min(4.2, 2.2 + Geo.lengthKm(route) / 6000)))
                        .frame(height: 230)
                        .listRowInsets(EdgeInsets())
                }
            }
            Section {
                StepRow(n: 1, title: buildTitle(trip, job), detail: buildDetail(trip, job), state: state(.build, trip, job))
                StepRow(n: 2, title: phone(trip) ? (trip.pack != nil || (job?.step.rawValue ?? 0) > 1 ? "Built on this phone" : "Build on this phone") : "Downloaded",
                        detail: downloadDetail(trip, job), state: state(.download, trip, job))
                StepRow(n: 3, title: "Sending to watch", detail: sendDetail(trip, job), state: state(.send, trip, job),
                        progress: job.flatMap { $0.totalBytes > 0 && $0.step == .send ? Double($0.sentBytes) / Double($0.totalBytes) : nil })
                StepRow(n: 4, title: "Watch confirms", detail: trip.packState == .onWatch ? "Checked and saved · \(trip.sentToWatch?.formatted(date: .omitted, time: .shortened) ?? "")" : "Checks the pack and saves it",
                        state: state(.confirm, trip, job))
                if trip.pack?.advisoriesStale == true && trip.pack?.dataDate != "none" && job == nil {
                    Label("The advisories may be out of date. Rebuild when you're online to refresh them.", systemImage: "clock.badge.exclamationmark")
                        .foregroundStyle(.orange).font(.subheadline)
                }
                if trip.pack?.dataDate == "none" && job == nil {
                    Label("This pack has no advisory zones: the advisory list couldn't be downloaded. Check Settings › Packs, then rebuild.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange).font(.subheadline)
                }
                if let e = job?.error {
                    Label(e, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.subheadline)
                }
            } footer: {
                Text("Flight Tracker must be open on the watch to receive the pack. If it isn't, the watch asks you to open it. The pack stays on the phone, so you can send it again in flight without internet.")
            }
            Section {
                if trip.pack == nil {
                    Button("Build pack") { Task { await model.buildAndSend(trip) } }.disabled(busy)
                    if model.gitHubConfigured {
                        Button("Download pack built elsewhere") { Task { await model.downloadOnly(trip) } }.disabled(busy)
                    }
                } else {
                    Button(trip.packState == .onWatch ? "Send to watch again" : "Send to watch") { Task { await model.sendPack(trip) } }
                        .disabled(busy)
                    Button(phone(trip) ? "Rebuild (checks for new advisories)" : "Rebuild with today's data") { Task { await model.buildAndSend(trip) } }.disabled(busy)
                }
                if busy && (job?.step == .send || job?.step == .confirm) {
                    Button("Cancel sending", role: .destructive) { model.cancelSend(trip) }
                }
            }
            detailMapSection(trip)
            if let p = trip.pack {
                Section("Pack contents") {
                    LabeledContent("Zones", value: "\(p.zones)")
                    LabeledContent("Cities", value: "\(p.cities)")
                    LabeledContent("Landmarks", value: "\(p.landmarks)")
                    LabeledContent("Countries", value: p.countries.joined(separator: ", "))
                    LabeledContent("Advisory data", value: p.dataDate == "none" ? "none saved" : p.dataDate)
                    LabeledContent("Restricted areas", value: restrictedText(p))
                    LabeledContent("Offline map", value: p.mapBytes == 0 ? "none"
                                   : p.mapBytes >= 1_048_576 ? String(format: "%.1f MB ✓", Double(p.mapBytes) / 1_048_576)
                                   : "\(max(1, p.mapBytes / 1024)) KB ✓")
                }
            }
            Section("Flight") {
                LabeledContent("Departure", value: trip.departure.formatted(date: .abbreviated, time: .shortened))
                NavigationLink {
                    SeatView(trip: Binding(get: { model.store.trips.first { $0.id == trip.id } ?? trip },
                                           set: { model.store.upsert($0) }))
                } label: {
                    LabeledContent("Seat", value: trip.seat.isEmpty ? "not set" : "\(trip.seat) · \(trip.seatInfo?.description ?? "")")
                }
                LabeledContent("Auto relay", value: model.autoRelay ? (trip.wantsAutoRelay ? "on (aisle or middle seat)" : "on") : "off in Settings")
                Button("Delete trip", role: .destructive) { confirmDelete = true }
            }
        }
        .navigationTitle(trip.route)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Edit") { editing = true } }
        .sheet(isPresented: $editing) { NavigationStack { NewTripView(trip: trip, editing: true) } }
        .confirmationDialog("Delete \(trip.route)?", isPresented: $confirmDelete) {
            Button("Delete trip and its pack", role: .destructive) { model.store.delete(trip); dismiss() }
        }
    }

    private func state(_ s: PackJob.Step, _ t: PlannedTrip, _ j: PackJob?) -> StepRow.State {
        if let j {
            if j.step.rawValue > s.rawValue { return .done }
            if j.step == s { return j.error != nil ? .failed : .active }
            return .waiting
        }
        switch s {
        case .build, .download: return t.pack != nil ? .done : .waiting
        case .send, .confirm: return t.packState == .onWatch ? .done : .waiting
        case .done: return .done
        }
    }

    @ViewBuilder
    private func detailMapSection(_ trip: PlannedTrip) -> some View {
        let counts = model.detailMapCounts(trip)
        Section {
            if let j = model.mapJobs[trip.id] {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Downloading detailed map").font(.subheadline.weight(.semibold))
                    ProgressView(value: j.total > 0 ? Double(j.done) / Double(j.total) : 0)
                    Text("\(j.done) of \(j.total) tiles").font(.caption).foregroundStyle(.secondary)
                    Text(model.detailMapWaiting ?? "Continues if you leave the app or lock the phone. Don't swipe the app away in the app switcher: that pauses it until you open the app again.")
                        .font(.caption).foregroundStyle(model.detailMapWaiting == nil ? Color.secondary : Color.orange)
                }
                Button("Stop", role: .destructive) { model.cancelDetailMap(trip) }
            } else if counts.need > 0 && counts.have >= counts.need {
                LabeledContent("Detailed map", value: String(format: "On the phone · %.1f MB", Double(TileStore.shared.bytes(model.tileKeys(trip))) / 1_048_576))
                Button("Delete detailed map", role: .destructive) { model.deleteDetailMap(trip) }
            } else {
                LabeledContent("Route ±400 km, airports ±100 km", value: String(format: "about %.0f MB", max(1, model.detailMapEstimateMB(trip))))
                Button(counts.have > 0 ? "Finish downloading (\(counts.need - counts.have) tiles)" : "Download detailed map") {
                    model.downloadDetailMap(trip)
                }
            }
        } header: { Text("Detailed map") } footer: {
            Text("NASA imagery for the phone's live map in flight mode: about 500 m per pixel along the route and 30 m around the airports. The pack works without it. \(model.mapsOnCellular ? "" : "Downloads on Wi-Fi only (Settings › Detailed maps).")")
        }
    }

    private func restrictedText(_ p: PackSummary) -> String {
        guard p.onPhone == true else { return "with the GitHub build" }
        guard let n = p.restrictedAreas else { return "not included (OpenAIP key in Settings)" }
        return "\(n)" + ((p.restrictedLeftOut ?? 0) > 0 ? " · \(p.restrictedLeftOut!) further away left out (size limit)" : "")
    }

    private func phone(_ t: PlannedTrip) -> Bool { t.pack.map { $0.onPhone == true } ?? !model.usesGitHub(t) }

    private func buildTitle(_ t: PlannedTrip, _ j: PackJob?) -> String {
        if phone(t) {
            if j?.step == .build && j?.error == nil { return "Checking advisories" }
            return t.pack != nil || (j?.step.rawValue ?? 0) > 0 ? (t.pack?.advisoriesStale == true ? "Advisories: saved list" : "Advisories checked") : "Check advisories"
        }
        if j?.step == .build && j?.error == nil { return "Building on GitHub" }
        return t.pack != nil || (j?.step.rawValue ?? 0) > 0 ? "Built on GitHub" : "Build on GitHub"
    }

    private func buildDetail(_ t: PlannedTrip, _ j: PackJob?) -> String {
        if let j, j.step == .build { return j.status.isEmpty ? "Starting" : j.status }
        if phone(t) { return t.pack?.advisoriesNote ?? "Downloads the latest list if there's internet" }
        guard let p = t.pack else { return "Runs the Build zone pack workflow" }
        var s = p.builtAt.formatted(date: .abbreviated, time: .shortened)
        if let sec = p.buildSeconds { s = "\(sec / 60) min \(sec % 60) s" }
        if let n = p.runNumber { s += " · run #\(n)" }
        return s
    }

    private func downloadDetail(_ t: PlannedTrip, _ j: PackJob?) -> String {
        if let j, j.step == .download { return j.status }
        guard let p = t.pack else { return phone(t) ? "A few seconds, no internet needed" : "Pack and offline map from GitHub Pages" }
        if p.onPhone == true {
            return String(format: "%.1f KB", Double(p.sizeBytes) / 1024) + " · \(p.parts) part\(p.parts == 1 ? "" : "s") · " + p.builtAt.formatted(date: .abbreviated, time: .shortened)
        }
        return String(format: "%.1f KB", Double(p.sizeBytes) / 1024) + " · \(p.parts) part\(p.parts == 1 ? "" : "s") · advisories \(shortDate(p.dataDate))"
    }

    private func sendDetail(_ t: PlannedTrip, _ j: PackJob?) -> String {
        if let j, j.step == .send || j.step == .confirm { return j.status }
        if t.packState == .onWatch { return "Sent \(t.sentToWatch?.formatted(date: .abbreviated, time: .shortened) ?? "")" }
        return "Over Bluetooth, via Garmin Connect"
    }
}

@MainActor
struct StepRow: View {
    enum State { case waiting, active, done, failed }
    let n: Int
    let title: String
    let detail: String
    let state: State
    var progress: Double? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle().fill(fill).frame(width: 24, height: 24)
                switch state {
                case .done: Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white)
                case .failed: Image(systemName: "xmark").font(.caption.bold()).foregroundStyle(.white)
                case .active: ProgressView().controlSize(.mini).tint(.white)
                case .waiting: Text("\(n)").font(.caption.bold()).foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body.weight(.semibold)).foregroundStyle(state == .waiting ? .secondary : .primary)
                Text(detail).font(.caption).foregroundStyle(.secondary)
                if let p = progress { ProgressView(value: p).tint(.blue) }
            }
        }
        .padding(.vertical, 2)
    }

    private var fill: Color {
        switch state {
        case .done: return .green
        case .failed: return .orange
        case .active: return .blue
        case .waiting: return Color(.tertiarySystemFill)
        }
    }
}
