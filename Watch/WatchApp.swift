import HealthKit
import SwiftUI
import WatchKit

/// Receives "start a workout" launches from the iPhone (HKHealthStore.startWatchApp).
final class WatchAppDelegate: NSObject, WKApplicationDelegate {
    func handle(_ workoutConfiguration: HKWorkoutConfiguration) {
        Task { @MainActor in WorkoutManager.shared.handlePhoneLaunch() }
    }
}

@main
struct C25KWatchApp: App {
    @WKApplicationDelegateAdaptor private var delegate: WatchAppDelegate
    @State private var workout = WorkoutManager.shared
    @State private var store = ProgressStore.shared

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environment(workout)
                .environment(store)
                .task {
                    #if DEBUG
                    // Simulator testing: `-voiceSample 1` plays the sample cue.
                    if UserDefaults.standard.bool(forKey: "voiceSample") {
                        print("C25K sample clip:", CueClips.url(for: CueClips.sample)?.lastPathComponent ?? "missing")
                        try? await Task.sleep(for: .seconds(1))
                        VoicePreview.shared.play()
                    }
                    // Simulator testing: launch with `-autostart w1d1` to jump straight into a run.
                    if let id = UserDefaults.standard.string(forKey: "autostart"), let day = C25KPlan.day(id: id) {
                        await workout.start(day)
                        return
                    }
                    #endif
                    await workout.requestAuthorization()
                }
        }
    }
}

extension SegmentKind {
    var color: Color {
        switch self {
        case .run: .orange
        case .walk: .green
        case .warmup, .cooldown: .cyan
        }
    }
    var symbol: String { self == .run ? "figure.run" : "figure.walk" }
}

struct WatchRootView: View {
    @Environment(WorkoutManager.self) private var workout

    var body: some View {
        if workout.summary != nil {
            SummaryView()
        } else if workout.isActive {
            ActiveWorkoutView()
        } else if workout.phase == .waitingForPhone {
            VStack(spacing: 8) {
                ProgressView()
                Text("Starting from iPhone…").font(.footnote)
            }
        } else {
            NavigationStack { HomeView() }
        }
    }
}

// MARK: Home

struct HomeView: View {
    @Environment(WorkoutManager.self) private var workout
    @Environment(ProgressStore.self) private var store
    @State private var picked: PlanDay?
    #if DEBUG
    // Simulator testing: launch with `-showSettings 1` to open Settings.
    @State private var showSettings = UserDefaults.standard.bool(forKey: "showSettings")
    #endif

    private var day: PlanDay? { picked ?? store.nextDay }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if let day {
                    Text(picked == nil ? "UP NEXT" : "SELECTED")
                        .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    Text(day.title).font(.title3.bold())
                    Text(day.summary).font(.footnote).foregroundStyle(.secondary)
                    Label(Format.clock(day.totalSeconds), systemImage: "clock")
                        .font(.footnote)

                    Button {
                        Task { await workout.start(day) }
                    } label: {
                        Label("Start", systemImage: "play.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                } else {
                    Text("Program complete! 🎉").font(.title3.bold())
                    Text("You finished all 27 runs.").font(.footnote)
                }

                NavigationLink { DayPickerView(picked: $picked) } label: {
                    Label("Choose day", systemImage: "list.bullet")
                }
                NavigationLink { WatchSettingsView() } label: {
                    Label("Settings", systemImage: "gearshape")
                }
                Text("\(store.completedCount) of \(C25KPlan.days.count) runs done")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("C25K")
        #if DEBUG
        .navigationDestination(isPresented: $showSettings) { WatchSettingsView() }
        #endif
    }
}

struct DayPickerView: View {
    @Environment(ProgressStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Binding var picked: PlanDay?

    var body: some View {
        List {
            ForEach(1...9, id: \.self) { week in
                Section("Week \(week)") {
                    ForEach(C25KPlan.days.filter { $0.week == week }) { day in
                        Button {
                            picked = day.id == store.nextDay?.id ? nil : day
                            dismiss()
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text("Day \(day.day)")
                                    Text(Format.clock(day.totalSeconds)).font(.caption2).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if store.isDone(day) { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Choose day")
    }
}

struct WatchSettingsView: View {
    @Environment(ProgressStore.self) private var store

    var body: some View {
        @Bindable var store = store
        Form {
            Toggle("Voice cues", isOn: $store.settings.voiceCues)
            Toggle("Haptics", isOn: $store.settings.haptics)
            Picker("Audio", selection: $store.settings.audioRoute) {
                ForEach(AudioRoute.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            Button("Play sample cue", systemImage: "play.circle") { VoicePreview.shared.play() }
            Picker("Speak cues on", selection: $store.settings.cueOutput) {
                ForEach(CueOutput.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            Toggle("Kilometres", isOn: $store.settings.useMetric)
        }
        .navigationTitle("Settings")
    }
}

// MARK: Active workout

struct ActiveWorkoutView: View {
    @State private var page = 1

    var body: some View {
        TabView(selection: $page) {
            ControlsView(page: $page).tag(0)
            MetricsView().tag(1)
        }
        .tabViewStyle(.page)
    }
}

struct MetricsView: View {
    @Environment(WorkoutManager.self) private var workout
    @Environment(ProgressStore.self) private var store
    @Environment(\.isLuminanceReduced) private var dimmed

    var body: some View {
        TimelineView(.periodic(from: .now, by: dimmed ? 1 : 0.5)) { ctx in
            if let t = workout.timeline {
                let pos = t.position(at: workout.activeElapsed(at: ctx.date))
                let next = pos.index + 1 < t.plan.segments.count ? t.plan.segments[pos.index + 1] : nil
                VStack(spacing: 4) {
                    HStack {
                        Label(pos.segment.kind.title, systemImage: pos.segment.kind.symbol)
                            .font(.headline).foregroundStyle(pos.segment.kind.color)
                        Spacer()
                        if workout.phoneConnected {
                            Image(systemName: "iphone").font(.caption2).foregroundStyle(.secondary)
                        }
                        if workout.phase == .paused {
                            Text("PAUSED").font(.caption2.bold()).foregroundStyle(.yellow)
                        }
                    }
                    ZStack {
                        Circle().stroke(pos.segment.kind.color.opacity(0.25), lineWidth: 8)
                        Circle().trim(from: 0, to: pos.progress)
                            .stroke(pos.segment.kind.color, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Text(Format.clock(Int(pos.segmentRemaining.rounded(.up))))
                            .font(.system(size: 40, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .minimumScaleFactor(0.5)
                    }
                    .padding(.horizontal, 14)
                    HStack {
                        Label("\(Int(workout.heartRate))", systemImage: "heart.fill")
                            .foregroundStyle(.red)
                        Spacer()
                        Text(Format.distance(workout.distance, metric: store.settings.useMetric))
                    }
                    .font(.footnote.monospacedDigit())
                    HStack {
                        if let next { Text("Next: \(next.kind.title) \(Format.clock(next.seconds))") }
                        Spacer()
                        Text(Format.clock(Int(pos.totalRemaining)) + " left")
                    }
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
                }
            }
        }
    }
}

struct ControlsView: View {
    @Environment(WorkoutManager.self) private var workout
    @Binding var page: Int

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                control(workout.phase == .paused ? "Resume" : "Pause",
                        workout.phase == .paused ? "play.fill" : "pause.fill", .yellow) {
                    workout.phase == .paused ? workout.resume() : workout.pause()
                    page = 1
                }
                control("Skip", "forward.end.fill", .blue) {
                    workout.skipSegment()
                    page = 1
                }
            }
            control("End", "xmark", .red) { workout.end() }
        }
        .padding(.horizontal, 4)
    }

    private func control(_ title: String, _ icon: String, _ tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack { Image(systemName: icon).font(.title3); Text(title).font(.caption) }
                .frame(maxWidth: .infinity, minHeight: 56)
        }
        .tint(tint)
    }
}

// MARK: Summary

struct SummaryView: View {
    @Environment(WorkoutManager.self) private var workout
    @Environment(ProgressStore.self) private var store

    var body: some View {
        ScrollView {
            if let r = workout.summary {
                VStack(alignment: .leading, spacing: 8) {
                    Image(systemName: r.completed ? "checkmark.seal.fill" : "flag.checkered")
                        .font(.largeTitle).foregroundStyle(r.completed ? .green : .yellow)
                    Text(r.completed ? "Run complete!" : "Run ended").font(.title3.bold())
                    Text(r.planDay?.title ?? "").foregroundStyle(.secondary)
                    Divider()
                    row("Time", Format.clock(r.activeSeconds))
                    if let d = r.distanceMeters { row("Distance", Format.distance(d, metric: store.settings.useMetric)) }
                    if let hr = r.averageHeartRate { row("Avg HR", "\(Int(hr)) bpm") }
                    if let next = store.nextDay { row("Next", next.shortTitle) }
                    Button("Done") { workout.dismissSummary() }
                        .buttonStyle(.borderedProminent).padding(.top, 6)
                }
            }
        }
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack { Text(k).foregroundStyle(.secondary); Spacer(); Text(v).monospacedDigit() }
    }
}
