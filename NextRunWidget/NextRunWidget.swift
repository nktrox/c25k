import SwiftUI
import WidgetKit

/// The next run at a glance: on the iPhone's Home and Lock Screens, and on watch faces
/// and in the Smart Stack. Tapping it opens the app.
struct NextRunWidget: Widget {
    private var families: [WidgetFamily] {
        #if os(watchOS)
        [.accessoryRectangular, .accessoryCircular, .accessoryCorner, .accessoryInline]
        #else
        [.systemSmall, .accessoryRectangular, .accessoryCircular, .accessoryInline]
        #endif
    }

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: NextRun.widgetKind, provider: NextRunProvider()) { entry in
            NextRunView(next: entry.next)
        }
        .configurationDisplayName("Next Run")
        .description("Your next run and how far you've come.")
        .supportedFamilies(families)
    }
}

struct NextRunEntry: TimelineEntry {
    let date: Date
    let next: NextRun
}

/// One entry that never expires: the app refreshes it when progress changes.
struct NextRunProvider: TimelineProvider {
    func placeholder(in context: Context) -> NextRunEntry { NextRunEntry(date: .now, next: .start) }

    func getSnapshot(in context: Context, completion: @escaping (NextRunEntry) -> Void) {
        completion(NextRunEntry(date: .now, next: .load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NextRunEntry>) -> Void) {
        completion(Timeline(entries: [NextRunEntry(date: .now, next: .load())], policy: .never))
    }
}

struct NextRunView: View {
    @Environment(\.widgetFamily) private var family
    let next: NextRun

    private var progress: Double { Double(next.completed) / Double(max(next.total, 1)) }
    private var doneText: String { "\(next.completed) of \(next.total) runs" }

    var body: some View {
        content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(next.day.map { "Next run: week \($0.week), day \($0.day). \(doneText) done." }
                                ?? "Hello 5K complete. All \(next.total) runs done.")
    }

    @ViewBuilder private var content: some View {
        switch family {
        case .accessoryCircular: circular
        case .accessoryInline: inline
        case .accessoryRectangular: rectangular
        #if os(watchOS)
        case .accessoryCorner: corner
        #endif
        default: small
        }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .top) {
                PipView(mood: next.day == nil ? .cheering : .happy, animated: false)
                    .frame(width: 58, height: 58)
                    .padding(.leading, -10)
                Spacer()
                Text("\(next.completed)/\(next.total)")
                    .font(.caption.weight(.semibold).monospacedDigit())
            }
            Spacer(minLength: 0)
            if let day = next.day {
                Text("UP NEXT").font(.caption2.weight(.bold)).opacity(0.75)
                Text(day.title).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                Text(Self.length(of: day))
                    .font(.caption).lineLimit(1).minimumScaleFactor(0.7)
            } else {
                Text("You're a runner!").font(.headline).lineLimit(2)
                Text("All \(next.total) runs done").font(.caption)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(PipPalette.ink)
        .containerBackground(PipPalette.yellow, for: .widget)
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Image(systemName: "figure.run")
                Text(next.day == nil ? "Hello 5K" : "Up next")
                Spacer()
                Text("\(next.completed)/\(next.total)").monospacedDigit()
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(PipPalette.orange)
            .widgetAccentable()
            Text(next.day?.title ?? "You're a runner!")
                .font(.headline).lineLimit(1).minimumScaleFactor(0.7)
            Text(next.day.map(Self.length) ?? "All \(next.total) runs done")
                .font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .containerBackground(PipPalette.orange.opacity(0.2), for: .widget)
    }

    private static func length(of day: PlanDay) -> String {
        "\(Format.clock(day.totalSeconds)) · \(day.runSeconds / 60) min running"
    }

    private var circular: some View {
        Gauge(value: progress) {
            EmptyView()
        } currentValueLabel: {
            if let day = next.day {
                VStack(spacing: -2) {
                    Text("W\(day.week)")
                    Text("D\(day.day)")
                }
                .font(.system(size: 14, weight: .bold, design: .rounded))
            } else {
                Image(systemName: "figure.run")
            }
        }
        .gaugeStyle(.accessoryCircularCapacity)
        .tint(PipPalette.orange)
        .widgetAccentable()
        .containerBackground(.clear, for: .widget)
    }

    private var inline: some View {
        Label(next.day.map { "Next: \($0.shortTitle)" } ?? "Hello 5K complete", systemImage: "figure.run")
            .containerBackground(.clear, for: .widget)
    }

    #if os(watchOS)
    private var corner: some View {
        Image(systemName: "figure.run")
            .font(.title3.weight(.bold))
            .foregroundStyle(PipPalette.orange)
            .widgetAccentable()
            .widgetLabel {
                Gauge(value: progress) { EmptyView() } currentValueLabel: { Text("") }
                    minimumValueLabel: { Text(next.day?.shortTitle ?? "Done") } maximumValueLabel: { Text("") }
                    .tint(PipPalette.orange)
            }
            .containerBackground(.clear, for: .widget)
    }
    #endif
}
