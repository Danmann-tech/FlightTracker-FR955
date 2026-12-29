import FlightKit
import SwiftUI

@MainActor
struct TripsView: View {
    @Environment(AppModel.self) private var model
    @State private var past = false
    @State private var newTrip = false

    var body: some View {
        List {
            Section {
                Picker("", selection: $past) {
                    Text("Upcoming").tag(false)
                    Text("Past").tag(true)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            if past {
                PastTripsSection()
            } else {
                upcoming
            }
        }
        .navigationTitle("Trips")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { WatchChip() } }
        .sheet(isPresented: $newTrip) { NavigationStack { NewTripView() } }
        .navigationDestination(for: UUID.self) { id in TripDetailView(tripId: id) }
        .navigationDestination(for: TripRecord.ID.self) { id in PastTripView(id: id) }
    }

    @ViewBuilder private var upcoming: some View {
        let trips = model.store.upcoming
        if let next = trips.first {
            Section("Next") {
                NavigationLink(value: next.id) { NextTripCard(trip: next) }
            }
        }
        if trips.count > 1 {
            Section("Later") {
                ForEach(trips.dropFirst()) { t in
                    NavigationLink(value: t.id) { TripRow(trip: t) }
                }
            }
        }
        Section {
            Button { newTrip = true } label: { Label("New trip", systemImage: "plus") }
        } footer: {
            if trips.isEmpty { Text("Add a flight to build its zone pack and send it to the watch.") }
        }
    }
}

@MainActor
struct NextTripCard: View {
    @Environment(AppModel.self) private var model
    let trip: PlannedTrip

    var body: some View {
        let a = model.airports
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(trip.route).font(.title3.bold())
                Spacer()
                PackBadge(trip: trip)
            }
            Text("\(a?.find(trip.origin)?.shortName ?? trip.origin) → \(a?.find(trip.dest)?.shortName ?? trip.dest) · \(trip.departure.dayShort)"
                 + distanceText)
                .font(.subheadline).foregroundStyle(.secondary)
            if let s = trip.seatInfo {
                Text("Seat \(trip.seat) · \(trip.windowSide.map { s.isWindow ? "\($0.rawValue) window" : "\($0.rawValue) side" } ?? s.description)"
                     + (trip.wantsAutoRelay ? " · auto relay" : ""))
                    .font(.subheadline)
            }
            if let p = trip.pack {
                Text("\(p.cities) cities · \(p.landmarks) landmarks · \(p.zones) zones · data \(shortDate(p.dataDate))")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private var distanceText: String {
        guard let a = model.airports?.find(trip.origin), let b = model.airports?.find(trip.dest) else { return "" }
        return " · \(Int(Geo.distanceKm(a.point, b.point)).formatted()) km"
    }
}

func shortDate(_ iso: String) -> String {
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd"
    guard let d = f.date(from: iso) else { return iso }
    return d.formatted(.dateTime.day().month(.abbreviated))
}

@MainActor
struct TripRow: View {
    let trip: PlannedTrip
    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(trip.route).font(.headline)
                Text(trip.departure.dayShort + (trip.via.isEmpty ? "" : " · via \(trip.via.joined(separator: " "))"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            PackBadge(trip: trip)
        }
    }
}

@MainActor
struct PackBadge: View {
    let trip: PlannedTrip
    var body: some View {
        switch trip.packState {
        case .onWatch: Text("On watch").badgeStyle(.green)
        case .ready: Text("Ready").badgeStyle(.blue)
        case .notBuilt: Text("Not built").badgeStyle(.gray)
        }
    }
}

extension Text {
    func badgeStyle(_ c: Color) -> some View {
        font(.caption.weight(.semibold)).foregroundStyle(c)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(c.opacity(0.18), in: Capsule())
    }
}

// MARK: - New / edit trip

@MainActor
struct NewTripView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var trip = PlannedTrip(origin: "", dest: "", departure: Calendar.current.date(byAdding: .day, value: 1, to: Date())!)
    var editing = false
    var onBuild: ((PlannedTrip) -> Void)?
    @State private var via = ""

    var body: some View {
        Form {
            Section {
                AirportField(label: "From", code: $trip.origin)
                AirportField(label: "To", code: $trip.dest)
                HStack {
                    Text("Via").frame(width: 60, alignment: .leading)
                    TextField("optional, e.g. VHHH", text: $via)
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                }
            } header: { Text("Route") } footer: {
                Text("Without \"via\", the route is the great circle. Add a stop or waypoint (airport code or lat,lon) for long or indirect flights.")
            }
            Section {
                DatePicker("Departure", selection: $trip.departure)
                NavigationLink {
                    SeatView(trip: $trip)
                } label: {
                    HStack {
                        Text("Seat")
                        Spacer()
                        Text(trip.seat.isEmpty ? "optional" : "\(trip.seat) · \(trip.seatInfo?.description ?? "?")")
                            .foregroundStyle(.secondary)
                    }
                }
                Stepper("Corridor width \(trip.corridorKm) km", value: $trip.corridorKm, in: 100...1000, step: 50)
            } header: { Text("Flight") } footer: {
                Text("The date sets the time zones and daylight saving. The seat sets your window side; an aisle or middle seat turns auto relay on for this trip.")
            }
            if model.gitHubConfigured {
                Section {
                    Picker("Build on", selection: Binding(get: { trip.buildOnGitHub ?? false }, set: { trip.buildOnGitHub = $0 })) {
                        Text("This phone").tag(false)
                        Text("GitHub").tag(true)
                    }
                    .pickerStyle(.segmented)
                } header: { Text("Build on") } footer: {
                    Text("This phone: a few seconds, works offline. GitHub: also includes OpenAIP restricted areas (with your repository's key), about 2 minutes.")
                }
            }
            if !editing {
                Section {
                    Button("Build pack") { save(build: true) }.disabled(!valid)
                } footer: {
                    Text((trip.buildOnGitHub ?? false) && model.gitHubConfigured
                         ? "Runs your \"Build zone pack\" workflow on GitHub. Usually about 2 minutes."
                         : "Built on this phone in a few seconds, then sent to the watch. Checks for new advisories if there's internet.")
                }
            }
        }
        .navigationTitle(editing ? "Edit trip" : "New trip")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button(editing ? "Save" : "Add") { save(build: false) }.disabled(!valid) }
        }
        .onAppear { via = trip.via.joined(separator: " ") }
    }

    private var valid: Bool { trip.origin.count >= 3 && trip.dest.count >= 3 && trip.origin != trip.dest }

    private func save(build: Bool) {
        if !editing { trip.sharpMap = model.sharpMaps }
        trip.via = via.split(separator: " ").map { String($0).uppercased() }
        model.store.upsert(trip)
        dismiss()
        if build { Task { await model.buildAndSend(trip) } }
        onBuild?(trip)
    }
}

/// Airport code field with search by ICAO, IATA, city or name (bundled OurAirports list).
@MainActor
struct AirportField: View {
    @Environment(AppModel.self) private var model
    let label: String
    @Binding var code: String
    @State private var searching = false

    var body: some View {
        Button { searching = true } label: {
            HStack {
                Text(label).frame(width: 60, alignment: .leading).foregroundStyle(.primary)
                if code.isEmpty {
                    Text("airport code or city").foregroundStyle(.tertiary)
                } else {
                    Text(code).bold().foregroundStyle(.primary)
                    Text("· " + (model.airports?.find(code)?.shortName ?? "")).foregroundStyle(.secondary)
                }
                Spacer()
            }
        }
        .sheet(isPresented: $searching) {
            NavigationStack { AirportSearch(code: $code) }
        }
    }
}

@MainActor
struct AirportSearch: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Binding var code: String
    @State private var text = ""

    var body: some View {
        List(model.airports?.search(text) ?? []) { a in
            Button {
                code = a.icao
                dismiss()
            } label: {
                VStack(alignment: .leading) {
                    Text("\(a.icao)\(a.iata.isEmpty ? "" : " · \(a.iata)")  \(a.shortName)").font(.headline)
                    Text("\(a.name) · \(a.country)").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "ICAO, IATA or city")
        .navigationTitle("Airport")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            if text.count == 4 && model.airports?.find(text) == nil {
                ToolbarItem(placement: .confirmationAction) { Button("Use \(text.uppercased())") { code = text.uppercased(); dismiss() } }
            }
        }
    }
}
