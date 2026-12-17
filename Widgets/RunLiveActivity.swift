import ActivityKit
import SwiftUI
import WidgetKit

@main
struct C25KWidgets: WidgetBundle {
    var body: some Widget {
        NextRunWidget()
        RunLiveActivity()
    }
}

private extension RunActivityAttributes.ContentState {
    var color: Color {
        if paused { return .yellow }
        switch kind {
        case "run": return .orange
        case "walk": return .green
        default: return .cyan
        }
    }
    var symbol: String {
        switch kind {
        case "run": "figure.run"
        case "walk": "figure.walk"
        case "warmup": "figure.walk.motion"
        default: "figure.cooldown"
        }
    }
    var label: String { paused ? "PAUSED · \(title)" : title }
}

/// Segment countdown that ticks by itself; a fixed time while paused.
private struct SegmentTimer: View {
    let state: RunActivityAttributes.ContentState

    var body: some View {
        if state.paused || state.segmentEnd <= state.segmentStart {
            Text(String(format: "%d:%02d", state.remaining / 60, state.remaining % 60))
        } else {
            Text(timerInterval: state.segmentStart...state.segmentEnd, countsDown: true, showsHours: false)
        }
    }
}

struct RunLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RunActivityAttributes.self) { context in
            let s = context.state
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Label(s.label, systemImage: s.symbol)
                        .font(.headline.weight(.heavy))
                        .foregroundStyle(s.color)
                        .lineLimit(1)
                    Text(context.attributes.dayTitle).font(.caption).foregroundStyle(.secondary)
                    if let next = s.next { Text(next).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
                SegmentTimer(state: s)
                    .font(.system(size: 44, weight: .heavy, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 130, alignment: .trailing)
            }
            .padding(16)
            .activityBackgroundTint(.black.opacity(0.85))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let s = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(s.label, systemImage: s.symbol)
                        .font(.headline.weight(.heavy)).foregroundStyle(s.color).lineLimit(1)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    SegmentTimer(state: s)
                        .font(.title2.weight(.heavy).monospacedDigit())
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 90, alignment: .trailing)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        Text(context.attributes.dayTitle)
                        Spacer()
                        if let next = s.next { Text(next) }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
            } compactLeading: {
                Image(systemName: s.symbol).foregroundStyle(s.color)
            } compactTrailing: {
                SegmentTimer(state: s)
                    .font(.footnote.weight(.bold).monospacedDigit())
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 40)
                    .foregroundStyle(s.color)
            } minimal: {
                Image(systemName: s.symbol).foregroundStyle(s.color)
            }
            .keylineTint(s.color)
        }
    }
}
