import FlightKit
import SwiftUI

@main
@MainActor
struct CompanionApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .onAppear { model.start() }
                .onOpenURL { model.handleURL($0) }
                .preferredColorScheme(.dark)
        }
    }
}

@MainActor
struct RootView: View {
    @Environment(AppModel.self) private var model
    @State private var tab = 0

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack { TripsView() }
                .tabItem { Label("Trips", systemImage: "airplane") }.tag(0)
            NavigationStack { LiveMapView(startRelay: { model.relay.start(); tab = 2 }) }
                .tabItem { Label("Live", systemImage: "location.north.line") }.tag(1)
            NavigationStack { RelayView() }
                .tabItem { Label("Relay", systemImage: "dot.radiowaves.left.and.right") }.tag(2)
            NavigationStack { SettingsView() }
                .tabItem { Label("Settings", systemImage: "gearshape") }.tag(3)
        }
        .overlay(alignment: .top) {
            if let b = model.banner {
                Text(b)
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(.thinMaterial, in: Capsule())
                    .padding(.top, 6)
                    .onTapGesture { model.banner = nil }
                    .task { try? await Task.sleep(nanoseconds: 5_000_000_000); model.banner = nil }
            }
        }
    }
}

/// "Forerunner 955 · connected" chip.
@MainActor
struct WatchChip: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let ok = model.linkState == .connected
        HStack(spacing: 6) {
            Circle().fill(ok ? Color.green : Color.orange).frame(width: 7, height: 7)
            Text(model.linkState == .noDevice ? "No watch chosen" : "\(model.link.deviceName) · \(model.linkState.label)")
        }
        .font(.caption.weight(.medium))
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(Color(.secondarySystemBackground), in: Capsule())
    }
}

extension Date {
    /// "Wed 24 Dec"
    var dayShort: String { formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) }
    /// "07:41"
    var hm: String { formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)) }
}

extension PosSource {
    var color: Color {
        switch self {
        case .watch: return .green
        case .phone: return .blue
        case .deadReckoning, .route: return .orange
        }
    }
}
