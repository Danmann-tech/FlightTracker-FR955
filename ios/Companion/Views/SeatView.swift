import FlightKit
import SwiftUI

/// Seat and view: the seat from the boarding pass, the aircraft type, and what
/// you'll see on each side with the sun.
@MainActor
struct SeatView: View {
    @Environment(AppModel.self) private var model
    @Binding var trip: PlannedTrip

    var body: some View {
        Form {
            Section {
                TextField("Seat, e.g. 23A", text: $trip.seat)
                    .textInputAutocapitalization(.characters).autocorrectionDisabled()
                Picker("Aircraft", selection: $trip.aircraft) {
                    Text("Unknown").tag("")
                    ForEach(SeatMaps.layouts, id: \.name) { Text($0.name).tag($0.name) }
                }
                if let s = trip.seatInfo {
                    VStack(spacing: 8) {
                        SeatRow(info: s)
                        Text(sideText(s)).font(.subheadline).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    if s.side != nil {
                        Toggle("Flip side (this airline's seat map differs)", isOn: $trip.flipSide)
                    }
                }
            } footer: {
                Text("With the aircraft type the app knows the seat letters; without it, it assumes A is the left window. Airlines vary, so you can flip the side.")
            }
            if let plan {
                let mine = trip.windowSide ?? .left
                Section(trip.windowSide == nil ? "Left side" : "On your side") {
                    items(plan.on(mine))
                }
                Section(trip.windowSide == nil ? "Right side" : "Other side") {
                    items(plan.on(mine.opposite))
                }
                Section {
                    Label(plan.sunNote, systemImage: "sun.max").font(.subheadline)
                } footer: {
                    Text("Times assume departure at \(trip.departure.hm) and typical airliner speeds.")
                }
            } else {
                Section { Text("Build the pack to see the cities and landmarks on each side.").foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("Seat")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var plan: ViewPlan? {
        guard let p = model.store.pack(for: trip.id) ?? (model.demoMode && trip.origin == "YSCB" && trip.dest == "YMML" ? DemoData.pack : nil)
        else { return nil }
        return ViewPlanner.plan(route: p.route, places: p.places, departure: trip.departure, seatSide: trip.windowSide)
    }

    private func sideText(_ s: SeatInfo) -> String {
        guard let side = trip.windowSide else { return "Centre section · no window" }
        return "\(s.position.rawValue.capitalized) · \(side.rawValue) side (facing forward)"
    }

    @ViewBuilder private func items(_ list: [ViewPlan.Item]) -> some View {
        if list.isEmpty {
            Text("Nothing notable").foregroundStyle(.secondary)
        }
        ForEach(list) { it in
            HStack {
                VStack(alignment: .leading) {
                    Text(it.name)
                    Text("\(it.kind == "c" || it.kind == "C" ? "city" : "landmark") · \(it.km) km away")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(it.time.hm).monospacedDigit().foregroundStyle(.secondary)
            }
        }
    }
}

/// A C · D E F with the chosen seat highlighted.
@MainActor
struct SeatRow: View {
    let info: SeatInfo
    var body: some View {
        HStack(spacing: 5) {
            ForEach(Array(info.groups.enumerated()), id: \.offset) { gi, g in
                if gi > 0 { Spacer().frame(width: 18) }
                ForEach(Array(g), id: \.self) { ch in
                    let window = (gi == 0 && ch == g.first) || (gi == info.groups.count - 1 && ch == g.last)
                    Text(String(ch))
                        .font(.headline)
                        .frame(width: 30, height: 34)
                        .foregroundStyle(ch == info.letter ? .white : .secondary)
                        .background(ch == info.letter ? Color.blue : Color(.tertiarySystemFill),
                                    in: UnevenRoundedRectangle(topLeadingRadius: 7, bottomLeadingRadius: 4,
                                                               bottomTrailingRadius: 4, topTrailingRadius: 7))
                        .overlay {
                            if window && ch != info.letter {
                                UnevenRoundedRectangle(topLeadingRadius: 7, bottomLeadingRadius: 4,
                                                       bottomTrailingRadius: 4, topTrailingRadius: 7)
                                    .stroke(Color.gray.opacity(0.6), lineWidth: 1.5)
                            }
                        }
                }
            }
        }
    }
}
