import ActivityKit
import SwiftUI
import WidgetKit

@main
struct FlightTrackerWidgets: WidgetBundle {
    var body: some Widget {
        RelayLiveActivity()
    }
}

/// Lock Screen and Dynamic Island view of the GPS relay. Turns orange when
/// the phone has had no GPS fix for 30 s.
struct RelayLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RelayActivityAttributes.self) { ctx in
            LockView(route: ctx.attributes.route, s: ctx.state)
                .padding(14)
                .activityBackgroundTint(Color.black.opacity(0.75))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { ctx in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(ctx.attributes.route, systemImage: "airplane").font(.caption.bold())
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(title(ctx.state)).font(.caption.bold()).foregroundStyle(color(ctx.state.mode))
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(ctx.state.detail).font(.caption).foregroundStyle(.secondary)
                }
            } compactLeading: {
                Image(systemName: "location.fill").foregroundStyle(color(ctx.state.mode))
            } compactTrailing: {
                Text(ctx.state.mode == .relaying ? "±\(ctx.state.accuracyM)" : short(ctx.state.mode))
                    .font(.caption2.bold()).foregroundStyle(color(ctx.state.mode))
            } minimal: {
                Image(systemName: "location.fill").foregroundStyle(color(ctx.state.mode))
            }
        }
    }
}

private func color(_ m: RelayActivityAttributes.Mode) -> Color {
    switch m {
    case .relaying: return .green
    case .paused: return .gray
    case .lost: return .orange
    case .starting, .searching: return .yellow
    }
}

private func short(_ m: RelayActivityAttributes.Mode) -> String {
    switch m {
    case .relaying: return "GPS"
    case .paused: return "Paused"
    case .lost: return "No GPS"
    case .starting, .searching: return "…"
    }
}

private func title(_ s: RelayActivityAttributes.ContentState) -> String {
    switch s.mode {
    case .starting: return "Phone GPS starting …"
    case .searching: return "Searching for GPS"
    case .relaying: return "Relaying GPS ±\(s.accuracyM) m"
    case .paused: return "Paused: watch has GPS"
    case .lost: return "No phone GPS"
    }
}

private struct LockView: View {
    let route: String
    let s: RelayActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: "airplane").foregroundStyle(.blue)
                Text("Flight Tracker").font(.subheadline.bold())
                Spacer()
                Text(route).font(.subheadline).foregroundStyle(.secondary)
            }
            Text(title(s)).font(.headline).foregroundStyle(color(s.mode))
            HStack(spacing: 4) {
                if let t = s.lastSent, s.mode == .relaying || s.mode == .lost {
                    Text("Sent")
                    Text(t, style: .relative)
                    Text("ago")
                }
                if let km = s.kmToGo { Text("· \(km.formatted()) km to go") }
                if s.lastSent == nil || !(s.mode == .relaying || s.mode == .lost) { Text(s.detail) }
            }
            .font(.caption).foregroundStyle(.secondary)
        }
    }
}
