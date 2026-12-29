import CoreLocation
import FlightKit
import SwiftUI

@MainActor
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var tokenText = ""
    @State private var advisoryCheck: String?
    @State private var openAIPText = ""
    @AppStorage("sendEvery") private var sendEvery = 5.0
    @AppStorage("pauseWhenWatchGPS") private var pauseWhenWatchGPS = true
    @AppStorage("liveActivity") private var liveActivity = true

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                LabeledContent("Device", value: model.linkState == .noDevice ? "none" : model.link.deviceName)
                LabeledContent("Status", value: model.linkState.label)
                if model.hasRealSDK {
                    Button("Choose another watch") { model.link.chooseDevice() }
                    Toggle("Demo mode (simulated watch)", isOn: $model.demoMode)
                        .onChange(of: model.demoMode) { model.switchLink() }
                }
            } header: { Text("Watch") } footer: {
                if model.hasRealSDK {
                    Text("Choosing the watch opens Garmin Connect's device picker; that's how Garmin's iOS SDK works.")
                } else {
                    Text("This build has no Garmin Connect IQ SDK (or runs in the simulator), so it uses a simulated watch. See ios/README.md to add the SDK.")
                }
            }
            if let sim = model.simulated {
                Section {
                    Toggle("Watch has GPS", isOn: Binding(get: { sim.watchHasGPS }, set: { sim.watchHasGPS = $0 }))
                    if sim.flying {
                        Button("End demo flight (sends trip record)") { sim.endFlight() }
                    } else {
                        Button("Start demo flight") {
                            let t = model.store.current ?? model.store.upcoming.first
                            let p = t.flatMap { model.store.pack(for: $0.id) } ?? DemoData.pack
                            sim.startFlight(route: p?.route ?? [], origin: p?.origin ?? "YSCB", dest: p?.dest ?? "YMML")
                        }
                    }
                    Button("Add demo trips") { model.addDemoTrip() }
                } header: { Text("Demo watch") } footer: {
                    Text("The demo flight runs ten times faster than real time. Turn off \"Watch has GPS\" to see auto relay start.")
                }
            }
            Section {
                Toggle("Download after building a pack", isOn: $model.autoDetailMaps)
                Toggle("Use mobile data", isOn: $model.mapsOnCellular)
            } header: { Text("Detailed maps") } footer: {
                Text("NASA imagery for each trip's route and airports, kept for flight mode and deleted a week after the flight. Tracks, photos and charts stay. The globe and the world map work without it.")
            }
            Section {
                NavigationLink("Built-in data") { BuiltInDataView() }
                LabeledContent("Advisories reviewed", value: model.savedZoneList()?.date ?? "not downloaded")
                LabeledContent("Last checked", value: model.zonesChecked?.formatted(date: .abbreviated, time: .shortened) ?? "never")
                TextField("Advisories list URL", text: $model.zonesURL)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                Button("Check for new advisories") {
                    Task { advisoryCheck = await model.checkAdvisories().fresh ? "List downloaded" : "Couldn't download the list. Check the connection and the URL above, and that Publish advisories has run on GitHub." }
                }
                if let c = advisoryCheck { Text(c).font(.caption).foregroundStyle(.secondary) }
                SecureField(model.openAIPKey.isEmpty ? "OpenAIP API key (optional)" : "OpenAIP key saved in Keychain", text: $openAIPText)
                    .onSubmit { if !openAIPText.isEmpty { model.openAIPKey = openAIPText; openAIPText = "" } }
                if !openAIPText.isEmpty {
                    Button("Save OpenAIP key") { model.openAIPKey = openAIPText; openAIPText = "" }
                } else if !model.openAIPKey.isEmpty {
                    LabeledContent("Restricted areas", value: model.openAIPChecked.map { "downloaded \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "download with the next pack")
                    Button("Remove OpenAIP key", role: .destructive) { model.openAIPKey = "" }
                }
            } header: { Text("Packs") } footer: {
                Text("Packs are built on this phone from the map data in the app and the advisories list, which you keep up to date in the project's advisories.yaml. Nothing else is needed. With a free OpenAIP key (openaip.net) packs also get restricted, danger and prohibited areas; the key stays in the Keychain and is sent only to OpenAIP.")
            }
            Section {
                TextField("you/flight-tracker", text: $model.repo)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField(model.hasToken ? "Saved in Keychain" : "Access token", text: $tokenText)
                    .onSubmit { if !tokenText.isEmpty { model.token = tokenText; tokenText = "" } }
                if !tokenText.isEmpty {
                    Button("Save token") { model.token = tokenText; tokenText = "" }
                } else if model.hasToken {
                    Button("Remove token", role: .destructive) { model.token = "" }
                }
                TextField("Pack URL (https://…/pack.json)", text: $model.packURL)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
            } header: { Text("GitHub build (optional)") } footer: {
                Text("Only needed to build packs on GitHub, which adds OpenAIP restricted areas. A fine-grained token that can only run this repository's workflows (Actions: read and write). It never leaves the Keychain except to start the workflow. The pack URL is on the workflow's summary page.")
            }
            Section {
                Toggle("Auto relay", isOn: $model.autoRelay)
                Stepper("Send every \(Int(sendEvery)) s", value: $sendEvery, in: 2...15)
                    .onChange(of: sendEvery) { model.relay.sendEvery = sendEvery }
                Toggle("Pause when the watch doesn't need it", isOn: $pauseWhenWatchGPS)
                    .onChange(of: pauseWhenWatchGPS) { model.relay.pauseWhenWatchHasGPS = pauseWhenWatchGPS }
                Toggle("Lock Screen status", isOn: $liveActivity)
                    .onChange(of: liveActivity) { model.relay.liveActivityOn = liveActivity }
                LabeledContent("Location access", value: authText(model.relay.authorization))
                if model.relay.authorization != .authorizedAlways {
                    Button("Allow location") { model.relay.requestPermission() }
                }
            } header: { Text("GPS relay") } footer: {
                Text("Auto relay starts the phone's GPS when the watch has had no fix for 2 minutes. From 2 hours before departure it keeps a low-power location session so it can hear the watch; that needs \"Always\" location access.")
            }
        }
        .navigationTitle("Settings")
    }
}

func authText(_ s: CLAuthorizationStatus) -> String {
    switch s {
    case .authorizedAlways: return "Always"
    case .authorizedWhenInUse: return "While using"
    case .denied: return "Denied (Settings app)"
    case .restricted: return "Restricted"
    default: return "Not asked yet"
    }
}

// MARK: - Relay

@MainActor
struct RelayView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let r = model.relay
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            List {
                Section {
                    VStack(spacing: 10) {
                        AccuracyRing(mode: r.mode, accuracy: r.last.map { Int($0.horizontalAccuracy) })
                        Text(headline).font(.title3.bold())
                        Text(subline).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }
                if r.mode == .relaying, let l = r.last {
                    Section {
                        HStack {
                            stat(l.speed >= 0 ? "\(Int(l.speed * Geo.ktPerMps))" : "–", "kt")
                            stat(l.verticalAccuracy > 0 ? Fmt.thousands(Int(l.altitude * Geo.ftPerM)) : "–", "ft GPS")
                            stat(l.course >= 0 ? String(format: "%03d°", Int(l.course)) : "–", "track")
                        }
                    }
                }
                if let s = model.status, s.sourceMode != nil, r.mode == .relaying || r.mode == .paused {
                    SourceSection(status: s, phoneAccM: r.last.map { Int($0.horizontalAccuracy) }, counts: model.sourceCounts)
                }
                if r.mode == .searching {
                    Section {
                        Label {
                            Text("Place the phone **against the window**, screen facing you. Your neighbour's window works too. Give it 1–2 minutes.")
                        } icon: { Image(systemName: "iphone.gen3.radiowaves.left.and.right") }
                    }
                }
                if r.mode == .paused {
                    Section {
                        LabeledContent("Watch GPS", value: model.status.map { $0.watchHasOwnGPS ? "good fix" : "none" } ?? "?")
                        LabeledContent("Phone GPS", value: r.last.map { "±\(Int($0.horizontalAccuracy)) m" } ?? "none")
                        if let b = r.batteryUsed, let t = r.startedAt {
                            let h = max(0.1, Date().timeIntervalSince(t) / 3600)
                            LabeledContent("Battery", value: "\(b)% used · \(Int(Double(b) / h))% / hour")
                        }
                        if let t = r.startedAt { LabeledContent("Relaying for", value: Fmt.duration(Int(Date().timeIntervalSince(t)))) }
                    }
                }
                Section {
                    check("Bluetooth to watch", model.linkState == .connected)
                    check("Watch app answering", model.status != nil)
                    LabeledContent("Watch's own GPS", value: watchGPSText)
                    LabeledContent("Location access", value: authText(r.authorization))
                } footer: {
                    Text("Flight mode is fine: it turns off radios that transmit. Keep Bluetooth on.")
                }
                Section {
                    if r.isOn {
                        Button("Stop relay", role: .destructive) { r.stop() }
                    } else {
                        Button("Start relay") { r.start() }
                    }
                }
            }
        }
        .navigationTitle("Relay")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { WatchChip() } }
    }

    private var headline: String {
        switch model.relay.mode {
        case .off: return "Relay off"
        case .armed: return "Auto relay ready"
        case .searching: return "Searching"
        case .relaying: return "Sending to watch"
        case .paused: return "Paused"
        }
    }

    private var subline: String {
        let r = model.relay
        switch r.mode {
        case .off: return "Sends the iPhone's GPS to the watch when the watch can't see the sky (aisle seat)."
        case .armed: return "Starts by itself if the watch loses GPS for 2 minutes."
        case .searching:
            if let t = r.startedAt, r.startedAutomatically { return "No phone GPS yet · started automatically at \(t.hm)" }
            return "No phone GPS yet. Nothing is sent until there is a fix."
        case .relaying:
            let ago = r.lastSent.map { Int(Date().timeIntervalSince($0)) } ?? 0
            return "Last sent \(ago) s ago · \(r.fixesSent) fixes"
        case .paused: return "The watch has a good fix of its own and doesn't need the phone's. The relay restarts if that changes."
        }
    }

    private var watchGPSText: String {
        guard let s = model.status else { return "unknown" }
        if s.watchHasOwnGPS { return "good" }
        return s.ownFixAgeS < 0 ? "none" : "lost \(Fmt.duration(s.ownFixAgeS)) ago"
    }

    private func stat(_ v: String, _ label: String) -> some View {
        VStack { Text(v).font(.title3.bold()).monospacedDigit(); Text(label).font(.caption).foregroundStyle(.secondary) }
            .frame(maxWidth: .infinity)
    }

    private func check(_ title: String, _ ok: Bool) -> some View {
        HStack {
            Text(title)
            Spacer()
            Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle").foregroundStyle(ok ? .green : .orange)
        }
    }
}

/// Ring coloured by phone GPS accuracy: green under 50 m, orange under 500 m, red above.
@MainActor
struct AccuracyRing: View {
    let mode: Relay.Mode
    let accuracy: Int?

    var body: some View {
        ZStack {
            Circle().stroke(Color(.tertiarySystemFill), lineWidth: 10)
            Circle().trim(from: 0, to: mode == .relaying || mode == .paused ? 1 : 0.25)
                .stroke(color, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                if let a = accuracy, mode == .relaying || mode == .paused {
                    Text("±\(a) m").font(.title2.bold())
                    Text("phone GPS").font(.caption).foregroundStyle(.secondary)
                } else {
                    Image(systemName: mode == .off ? "location.slash" : "location").font(.title)
                }
            }
        }
        .frame(width: 130, height: 130)
    }

    private var color: Color {
        guard let a = accuracy, mode == .relaying || mode == .paused else { return .yellow }
        if mode == .paused { return .gray }
        return a < 50 ? .green : a < 500 ? .orange : .red
    }
}


/// Which position source the watch is using, both errors, and how this flight has been split.
@MainActor
struct SourceSection: View {
    let status: WatchStatus
    let phoneAccM: Int?
    let counts: [PosSource: Int]

    var body: some View {
        Section {
            LabeledContent {
                Text(phoneText)
            } label: {
                Label("Phone", systemImage: "iphone").foregroundStyle(status.source == .phone ? .green : .primary)
            }
            LabeledContent {
                Text(watchText)
            } label: {
                Label("Watch", systemImage: "applewatch").foregroundStyle(status.source == .watch ? .blue : .primary)
            }
            if total > 0 {
                VStack(alignment: .leading, spacing: 4) {
                    GeometryReader { g in
                        HStack(spacing: 0) {
                            ForEach(order, id: \.self) { k in
                                Rectangle().fill(color(k)).frame(width: g.size.width * share(k))
                            }
                        }
                    }
                    .frame(height: 8).clipShape(Capsule())
                    HStack {
                        Text("Phone \(pct(.phone)) %"); Spacer(); Text("Watch \(pct(.watch)) %"); Spacer(); Text("Estimate \(pct(.deadReckoning)) %")
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text(headline)
        } footer: {
            Text(footer)
        }
    }

    private var headline: String {
        switch status.source {
        case .phone: return "Watch is using this phone"
        case .watch: return "Watch is using its own GPS"
        default: return "Watch is estimating its position"
        }
    }

    private var footer: String {
        let mode = status.sourceMode ?? .best
        switch mode {
        case .best: return status.watchGPSPaused
            ? "Best fix. The watch has paused its own GPS while this phone is better, and checks again every 15 minutes."
            : "Best fix: the watch uses whichever is more accurate, and switches only when the other is clearly better."
        case .watchFirst: return "Watch first: this phone is used only when the watch has no fix."
        case .phoneFirst: return "Phone first: this phone is used whenever it sends fixes."
        }
    }

    private var phoneText: String {
        if let e = status.phoneErrM { return "±\(e) m" + (status.source == .phone ? " · in use" : "") }
        return phoneAccM.map { "±\($0) m · not used yet" } ?? "no fix"
    }

    private var watchText: String {
        if status.watchGPSPaused { return "paused" }
        guard let e = status.watchErrM else { return "no fix" }
        let grade = e <= 25 ? "good" : e <= 100 ? "usable" : "poor"
        return "about \(e) m · \(grade)" + (status.source == .watch ? " · in use" : "")
    }

    private let order: [PosSource] = [.phone, .watch, .deadReckoning]
    private var total: Int { counts.values.reduce(0, +) }
    private func share(_ k: PosSource) -> CGFloat { total == 0 ? 0 : CGFloat(counts[k] ?? 0) / CGFloat(total) }
    private func pct(_ k: PosSource) -> Int { Int((share(k) * 100).rounded()) }
    private func color(_ k: PosSource) -> Color { k == .phone ? .green : k == .watch ? .blue : .orange }
}


/// What ships inside the app for building packs and drawing maps, and the credits.
@MainActor
struct BuiltInDataView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            Section {
                LabeledContent("Cities, landmarks, map", value: "Natural Earth 5.1")
                LabeledContent("Airports", value: "\(model.airports?.all.count ?? 0) · OurAirports")
                LabeledContent("Countries, time zones", value: "0.25° grid")
                LabeledContent("Globe", value: "NASA Blue Marble, Black Marble")
                LabeledContent("Size", value: sizeText)
            } header: { Text("In the app") } footer: {
                Text("Updated with each app update. Places and borders change slowly, so this stays useful for years.")
            }
            Section("Downloaded") {
                LabeledContent("Advisories", value: model.savedZoneList().map { "\($0.entries.count) zones · reviewed \($0.date)" } ?? "none")
            }
            Section("Credits") {
                Text("Natural Earth and OurAirports: public domain. Time zones: timezone-boundary-builder, ODbL, © OpenStreetMap contributors. FIR boundaries: VATSpy data project, CC BY-SA 4.0. Imagery: we acknowledge the use of imagery provided by services from NASA's Global Imagery Browse Services (GIBS), part of NASA's Earth Science Data and Information System (ESDIS).")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Built-in data")
    }

    private var sizeText: String {
        let names = ["places.json", "grid.json", "map.json", "day.jpg", "night.jpg", "airports.json"]
        let bytes = names.compactMap { Bundle.main.url(forResource: $0, withExtension: nil) }
            .compactMap { (try? $0.resourceValues(forKeys: [.fileSizeKey]))?.fileSize }.reduce(0, +)
        return String(format: "%.1f MB", Double(bytes) / 1_048_576)
    }
}
