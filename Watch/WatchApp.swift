import HealthKit
import SwiftUI
import WatchKit

/// Receives "start a workout" launches from the iPhone (HKHealthStore.startWatchApp).
/// Also picks up a run that the app dropped.
final class WatchAppDelegate: NSObject, WKApplicationDelegate {
    func applicationDidFinishLaunching() {
        MainActor.assumeIsolated { WorkoutManager.shared.recoverIfNeeded() }
    }

    /// watchOS relaunches the app after a crash during a workout and calls this. The run
    /// has normally been picked up by then, in which case this does nothing.
    func handleActiveWorkoutRecovery() {
        Task { @MainActor in WorkoutManager.shared.recoverIfNeeded() }
    }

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
                        // `-startAt 290` jumps that many seconds into the run.
                        let at = UserDefaults.standard.double(forKey: "startAt")
                        if at > 0 { workout.debugJump(to: at) }
                        // `-demoMetrics 1` shows made-up heart rate, pace and distance.
                        if UserDefaults.standard.bool(forKey: "demoMetrics") { workout.showDemoMetrics() }
                        return
                    }
                    // Simulator testing: `-demoSummary w1d1` shows a made-up summary;
                    // `-noAuth 1` skips the Health prompt.
                    if let id = UserDefaults.standard.string(forKey: "demoSummary"), let day = C25KPlan.day(id: id) {
                        workout.showDemoSummary(day)
                        return
                    }
                    if UserDefaults.standard.bool(forKey: "noAuth") { return }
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
    var symbol: String {
        switch self {
        case .run: "figure.run"
        case .walk: "figure.walk"
        case .warmup: "figure.walk.motion"
        case .cooldown: "figure.cooldown"
        }
    }
    /// Short all-caps name for the run screen's band.
    var bandTitle: String {
        switch self {
        case .run: "RUN"
        case .walk: "WALK"
        case .warmup: "WARM-UP"
        case .cooldown: "COOL-DOWN"
        }
    }
    /// What the next segment is called in "RUN IN" / "WALK IN".
    var nextWord: String { self == .run ? "RUN" : "WALK" }
}

struct WatchRootView: View {
    @Environment(WorkoutManager.self) private var workout

    var body: some View {
        if workout.summary != nil {
            NavigationStack { SummaryView() }
        } else if workout.phase == .countdown {
            NavigationStack { StartCountdownView() }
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
    @State private var showPicker = false
    @State private var showSettings = false

    private var day: PlanDay? { picked ?? store.nextDay }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if picked == nil {
                    let pip = PipStory.greeting(next: store.nextDay, records: store.records)
                    HStack(spacing: 8) {
                        PipView(mood: pip.mood, motion: pip.mood == .cheering ? .cheer : .run, legColor: .white)
                            .frame(width: 40, height: 40)
                        Text(pip.title).font(.footnote.weight(.semibold))
                            .lineLimit(2).minimumScaleFactor(0.8)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Pip says: \(pip.title)")
                }
                if let day {
                    Text(picked == nil ? "UP NEXT" : "SELECTED")
                        .font(.caption2.weight(.semibold)).foregroundStyle(.orange)
                    Text(day.title).font(.headline)
                    Text(day.summary).font(.footnote).foregroundStyle(.secondary)
                        .lineLimit(2).minimumScaleFactor(0.8)
                    Button {
                        Task { await workout.start(day) }
                    } label: {
                        PipPrimaryLabel(minHeight: 52) {
                            Label("Start · \(Format.clock(day.totalSeconds))", systemImage: "play.fill")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(PipPalette.orange)
                    WeekProgress(week: day.week, current: day)
                } else {
                    Text("Program complete! 🎉").font(.title3.bold())
                    Text("\(store.completedCount) of \(C25KPlan.days.count) runs done.").font(.footnote)
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Choose day", systemImage: "list.bullet") { showPicker = true }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Settings", systemImage: "gearshape") { showSettings = true }
            }
        }
        .navigationDestination(isPresented: $showPicker) { DayPickerView(picked: $picked) }
        .navigationDestination(isPresented: $showSettings) { WatchSettingsView() }
        #if DEBUG
        // Simulator testing: launch with `-showSettings 1` to open Settings.
        .onAppear { if UserDefaults.standard.bool(forKey: "showSettings") { showSettings = true } }
        #endif
    }
}

/// One line of progress: this week's three days as dots, then runs done overall.
struct WeekProgress: View {
    @Environment(ProgressStore.self) private var store
    let week: Int
    let current: PlanDay

    var body: some View {
        HStack(spacing: 5) {
            Text("Week \(week)")
            ForEach(C25KPlan.days.filter { $0.week == week }) { d in
                if store.isDone(d) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                } else if d.id == current.id {
                    Image(systemName: "circle.inset.filled").foregroundStyle(.orange)
                } else {
                    Image(systemName: "circle").foregroundStyle(.secondary)
                }
            }
            Text("· \(store.completedCount)/\(C25KPlan.days.count)")
        }
        .font(.footnote).foregroundStyle(.secondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Week \(week): \(C25KPlan.days.filter { $0.week == week && store.isDone($0) }.count) of 3 done. \(store.completedCount) of \(C25KPlan.days.count) runs done overall.")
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

/// Plays the sample cue, and while it plays offers to stop it.
struct SampleCueButton: View {
    private let preview = VoicePreview.shared

    var body: some View {
        Button(preview.isPlaying ? "Stop sample cue" : "Play sample cue",
               systemImage: preview.isPlaying ? "stop.circle" : "play.circle") { preview.toggle() }
    }
}

struct WatchSettingsView: View {
    @Environment(ProgressStore.self) private var store

    var body: some View {
        @Bindable var store = store
        Form {
            Picker("Voice cues", selection: $store.settings.voiceCueLevel) {
                ForEach(VoiceCues.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            Toggle("Motivation", isOn: $store.settings.motivation)
                .disabled(store.settings.voiceCueLevel != .on)
            Toggle("Haptics", isOn: $store.settings.haptics)
            SampleCueButton()
            Picker("Speak cues on", selection: $store.settings.cueOutput) {
                ForEach(CueOutput.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            Toggle("Kilometres", isOn: $store.settings.useMetric)
            NavigationLink("Cue log") { CueLogView() }
            Text(Format.appVersion)
                .font(.footnote).foregroundStyle(.secondary)
                .listRowBackground(Color.clear)
        }
        .navigationTitle("Settings")
    }
}

/// What happened to each recent cue, newest first (see CueLog).
struct CueLogView: View {
    @State private var lines: [String] = []

    var body: some View {
        List(Array(lines.enumerated()), id: \.offset) { _, line in
            Text(line).font(.caption2)
        }
        .overlay {
            if lines.isEmpty { Text("Cues from your runs show here.").font(.footnote).foregroundStyle(.secondary) }
        }
        .navigationTitle("Cue log")
        .onAppear { lines = CueLog.lines.reversed() }
    }
}

// MARK: Countdown

/// 3-2-1 before a run, with Start now and Cancel buttons side by side. Neither is a
/// whole-screen tap, so a near miss on Cancel doesn't start the run.
struct StartCountdownView: View {
    @Environment(WorkoutManager.self) private var workout

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { ctx in
            let left = max(1, Int((workout.countdownEnd ?? ctx.date).timeIntervalSince(ctx.date).rounded(.up)))
            let first = workout.plan?.segments.first
            VStack(spacing: 4) {
                Text("\(left)")
                    .font(.system(size: 88, weight: .heavy, design: .rounded))
                    .foregroundStyle(first?.kind.color ?? .cyan)
                    .contentTransition(.numericText(countsDown: true))
                    .animation(.snappy, value: left)
                if let first {
                    HStack(spacing: 4) {
                        PipView(mood: .determined, motion: .run, legColor: .white)
                            .frame(width: 26, height: 26)
                        Text("\(first.kind.title) \(Format.clock(first.seconds))")
                            .font(.headline).foregroundStyle(.white)
                    }
                }
                Spacer(minLength: 4)
                HStack(spacing: 6) {
                    Button("Cancel") { workout.cancelCountdown() }
                        .buttonStyle(.bordered)
                    Button { workout.skipCountdown() } label: {
                        Text("Start").foregroundStyle(PipPalette.ink).fontWeight(.semibold)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(PipPalette.orange)
                    .accessibilityLabel("Start now")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: Active workout

struct ActiveWorkoutView: View {
    #if DEBUG
    // Simulator testing: `-page 0` opens on the controls, `-page 2` on music.
    @State private var page = UserDefaults.standard.object(forKey: "page") == nil ? 1 : UserDefaults.standard.integer(forKey: "page")
    #else
    @State private var page = 1
    #endif

    var body: some View {
        TabView(selection: $page) {
            ControlsView(page: $page).tag(0)
            MetricsView().tag(1)
            NowPlayingView().tag(2)
        }
        .tabViewStyle(.page)
    }
}

struct MetricsView: View {
    @Environment(WorkoutManager.self) private var workout
    @Environment(\.isLuminanceReduced) private var dimmed

    var body: some View {
        TimelineView(.periodic(from: .now, by: dimmed ? 1 : 0.25)) { ctx in
            if let t = workout.timeline {
                let elapsed = workout.activeElapsed(at: ctx.date)
                let pos = t.position(at: elapsed)
                let next = pos.index + 1 < t.plan.segments.count ? t.plan.segments[pos.index + 1] : nil
                let left = Int(pos.segmentRemaining.rounded(.up))
                let running = workout.phase == .running
                if running, let next, left <= 5 {
                    SegmentChangeView(word: "\(next.kind.nextWord) IN", big: "\(left)",
                                      detail: "for \(Format.clock(next.seconds))", color: next.kind.color, bigSize: 100)
                } else if running, pos.index > 0, pos.segmentElapsed < 1.5 {
                    // Just switched: name the new segment for a moment, clock already running.
                    SegmentChangeView(word: pos.segment.kind.bandTitle, big: Format.clock(left),
                                      detail: nil, color: pos.segment.kind.color, bigSize: 84)
                } else {
                    RunDashboard(timeline: t, pos: pos, elapsed: elapsed, next: next, left: left)
                }
            }
        }
    }
}

/// Full-screen takeover around a segment change: solid phase colour with black text
/// (readable in sun); black with coloured text when the wrist is down.
struct SegmentChangeView: View {
    @Environment(\.isLuminanceReduced) private var dimmed
    let word: String
    let big: String
    let detail: String?
    let color: Color
    let bigSize: CGFloat

    var body: some View {
        VStack(spacing: -6) {
            Text(word).font(.title3.weight(.heavy))
            Text(big)
                .font(.system(size: bigSize, weight: .heavy, design: .rounded))
                .monospacedDigit()
                .minimumScaleFactor(0.5).lineLimit(1)
                .contentTransition(.numericText(countsDown: true))
            if let detail { Text(detail).font(.title3.weight(.bold).monospacedDigit()) }
        }
        .foregroundStyle(dimmed ? color : .black)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(dimmed ? Color.black : color)
        .ignoresSafeArea()
        .animation(.snappy, value: big)
    }
}

struct RunDashboard: View {
    @Environment(WorkoutManager.self) private var workout
    @Environment(ProgressStore.self) private var store
    @Environment(\.isLuminanceReduced) private var dimmed
    let timeline: Timeline
    let pos: Timeline.Position
    let elapsed: Double
    let next: Segment?
    let left: Int

    /// Heart rate, pace and distance on one line.
    private func readings(size: CGFloat, settled: Bool, metric: Bool) -> some View {
        let icon = Font.system(size: size * 0.7)
        let unit = Font.system(size: size * 0.6, design: .rounded)
        return HStack(alignment: .firstTextBaseline, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Image(systemName: "heart.fill").foregroundStyle(.red).font(icon)
                if workout.heartRate > 0 {
                    Text("\(Int(workout.heartRate))")
                } else if settled {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow).font(icon)
                        .accessibilityLabel("No heart rate")
                } else {
                    Text("--")
                }
            }
            Spacer(minLength: 6)
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                if workout.pace == nil, workout.distance == 0, settled {
                    Image(systemName: "location.slash.fill").foregroundStyle(.yellow).font(icon)
                        .accessibilityLabel("No GPS")
                } else {
                    Text(Format.pace(workout.pace, metric: metric))
                }
                Text(Format.paceUnit(metric: metric)).font(unit).foregroundStyle(.secondary)
            }
            Spacer(minLength: 6)
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text(String(format: "%.2f", workout.distance / (metric ? 1000 : 1609.344)))
                Text(metric ? "km" : "mi").font(unit).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        }
        .font(.system(size: size, weight: .semibold, design: .rounded).monospacedDigit())
    }

    var body: some View {
        let kind = pos.segment.kind
        let metric = store.settings.useMetric
        let paused = workout.phase == .paused
        let phaseName: String = {
            if let n = timeline.runNumber(at: pos.index), n.of > 1 { return "RUN \(n.number)/\(n.of)" }
            return kind.bandTitle
        }()
        // No sensor data well into the run: show a warning instead of "--".
        let settled = elapsed > 30 && !paused

        VStack(spacing: 5) {
            // Phase band: the one thing to read at a glance. The pause glyph is also
            // the double-tap target.
            HStack(spacing: 5) {
                Image(systemName: kind.symbol)
                Text(paused ? "PAUSED · \(phaseName)" : phaseName)
                Spacer(minLength: 2)
                Button {
                    paused ? workout.resume() : workout.pause()
                } label: {
                    Image(systemName: paused ? "play.fill" : "pause.fill")
                        .font(.body.weight(.bold))
                        .frame(width: 44, height: 36)
                        .background(.black.opacity(0.2), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .handGestureShortcut(.primaryAction)
                .accessibilityLabel(paused ? "Resume" : "Pause")
            }
            .font(.title3.weight(.heavy))
            .lineLimit(1).minimumScaleFactor(0.6)
            .foregroundStyle(.black)
            .padding(.leading, 8).padding(.trailing, 4).padding(.vertical, 3)
            .background(paused ? Color.yellow : kind.color, in: RoundedRectangle(cornerRadius: 10))
            .opacity(dimmed ? 0.55 : 1)

            Text(Format.clock(left))
                .font(.system(size: 72, weight: .heavy, design: .rounded))
                .monospacedDigit()
                .minimumScaleFactor(0.5).lineLimit(1)
                .foregroundStyle(paused ? Color.secondary : Color.white)
                .frame(maxWidth: .infinity)

            // The largest size that shows all three readings in full: paces of 10 minutes
            // or more are a digit longer.
            ViewThatFits(in: .horizontal) {
                ForEach([24, 22, 20, 18, 17, 16, 15, 14], id: \.self) { size in
                    readings(size: size, settled: settled, metric: metric)
                }
            }
            .foregroundStyle(.white)
            .lineLimit(1).minimumScaleFactor(0.7)

            WorkoutStrip(timeline: timeline, elapsed: elapsed).frame(height: 10)
                .opacity(dimmed ? 0.55 : 1)

            HStack {
                if let next { Text("Next: \(next.kind == .run ? "Run" : "Walk") \(Format.clock(next.seconds))") }
                Spacer()
                Text("\(Format.clock(Int(pos.totalRemaining))) left")
            }
            .font(.footnote.monospacedDigit()).foregroundStyle(.white)
            .lineLimit(1).minimumScaleFactor(0.7)
        }
    }
}

/// The whole session as a bar of segments, filled up to now, with a white marker
/// for where you are. Runs are drawn taller than walks so it reads without colour.
struct WorkoutStrip: View {
    let timeline: Timeline
    let elapsed: Double

    var body: some View {
        Canvas { ctx, size in
            let total = Double(timeline.total)
            var x = 0.0
            for (i, seg) in timeline.plan.segments.enumerated() {
                let w = size.width * Double(seg.seconds) / total
                let width = max(0, w - 1.5)
                let h = seg.kind.isRun ? size.height : size.height * 0.55
                let y = size.height - h
                ctx.fill(Path(roundedRect: CGRect(x: x, y: y, width: width, height: h), cornerRadius: 1.5),
                         with: .color(seg.kind.color.opacity(0.5)))
                let done = min(max(elapsed - Double(timeline.starts[i]), 0), Double(seg.seconds))
                if done > 0 {
                    ctx.fill(Path(roundedRect: CGRect(x: x, y: y, width: width * done / Double(seg.seconds), height: h), cornerRadius: 1.5),
                             with: .color(seg.kind.color))
                }
                x += w
            }
            let mx = size.width * min(elapsed / max(total, 1), 1)
            ctx.fill(Path(roundedRect: CGRect(x: min(max(mx - 1.5, 0), size.width - 3), y: 0, width: 3, height: size.height), cornerRadius: 1.5),
                     with: .color(.white))
        }
        .accessibilityElement()
        .accessibilityLabel("\(Int(min(elapsed / Double(max(timeline.total, 1)), 1) * 100)) percent of the workout done")
    }
}

struct ControlsView: View {
    @Environment(WorkoutManager.self) private var workout
    @Binding var page: Int
    @State private var confirmEnd = false
    @State private var confirmSkip = false

    var body: some View {
        let paused = workout.phase == .paused
        Grid(horizontalSpacing: 8, verticalSpacing: 8) {
            GridRow {
                control("Lock", "drop.fill", .cyan) {
                    WKInterfaceDevice.current().enableWaterLock()
                    page = 1
                }
                control("Skip", "forward.end.fill", .blue) { confirmSkip = true }
            }
            GridRow {
                control("End", "xmark", .red) {
                    if workout.timeline?.isFinished(at: workout.activeElapsed() + 1) == true { workout.end() }
                    else { confirmEnd = true }
                }
                control(paused ? "Resume" : "Pause", paused ? "play.fill" : "pause.fill", .yellow) {
                    paused ? workout.resume() : workout.pause()
                    page = 1
                }
            }
        }
        .padding(.horizontal, 4)
        .confirmationDialog("End this run early?", isPresented: $confirmEnd) {
            Button("End run", role: .destructive) { workout.end() }
        } message: { Text("It won't count as done.") }
        .confirmationDialog("Skip to the next segment?", isPresented: $confirmSkip) {
            Button("Skip") { workout.skipSegment(); page = 1 }
        }
    }

    private func control(_ title: String, _ icon: String, _ tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.title2).foregroundStyle(tint)
                Text(title).font(.footnote.weight(.semibold)).foregroundStyle(.white)
            }
            .frame(maxWidth: .infinity, minHeight: 64)
        }
        .tint(tint)
    }
}

// MARK: Summary

struct SummaryView: View {
    @Environment(WorkoutManager.self) private var workout
    @Environment(ProgressStore.self) private var store

    /// The run whose milestone moment has been shown and dismissed.
    @State private var celebrated: UUID?

    var body: some View {
        if let r = workout.summary, let moment = PipStory.milestone(for: r, records: store.records), celebrated != r.id {
            WatchMilestoneView(line: moment) { celebrated = r.id }
        } else {
            details
        }
    }

    private var details: some View {
        ScrollView {
            if let r = workout.summary {
                let metric = store.settings.useMetric
                let pip = PipStory.reaction(to: r)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        PipView(mood: pip.mood, motion: pip.mood == .cheering ? .cheer : .still, legColor: .white)
                            .frame(width: 44, height: 44)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(pip.title).font(.headline).lineLimit(2).minimumScaleFactor(0.7)
                            Text((r.planDay?.shortTitle ?? "") + (r.completed ? "" : " · ended early"))
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    Text(pip.message).font(.footnote)

                    Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                        GridRow {
                            stat("TIME", Format.clock(r.activeSeconds), .yellow)
                            stat("DISTANCE", r.distanceMeters.map { Format.distance($0, metric: metric) } ?? "--", .blue)
                        }
                        GridRow {
                            stat("AVG PACE", r.distanceMeters.map { Format.pace(Double(r.activeSeconds) / $0, metric: metric) + Format.paceUnit(metric: metric) } ?? "--", .pink)
                            stat("AVG HR", r.averageHeartRate.map { "\(Int($0))" } ?? "--", .red)
                        }
                    }

                    Text(programLine).font(.footnote).foregroundStyle(.secondary)

                    let runs = (r.intervals ?? []).filter { $0.kind == .run }
                    if !runs.isEmpty {
                        Text("RUNS").font(.caption2.weight(.semibold)).foregroundStyle(.orange).padding(.top, 4)
                        ForEach(Array(runs.enumerated()), id: \.offset) { i, s in
                            HStack {
                                Text("\(i + 1)").foregroundStyle(.orange).frame(width: 18, alignment: .leading)
                                Text(Format.clock(s.seconds))
                                Spacer()
                                Text(s.meters.map { Format.pace(Double(s.seconds) / $0, metric: metric) + Format.paceUnit(metric: metric) } ?? "--")
                                    .foregroundStyle(.secondary)
                            }
                            .font(.footnote.monospacedDigit())
                        }
                    }

                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Done", systemImage: "checkmark") { workout.dismissSummary() }
            }
        }
    }

    private var programLine: String {
        let done = "\(store.completedCount)/\(C25KPlan.days.count) done"
        guard let next = store.nextDay else { return done + " · program complete" }
        return done + " · next \(next.shortTitle)"
    }

    private func stat(_ label: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            Text(value).font(.system(.title3, design: .rounded).weight(.semibold).monospacedDigit())
                .foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Full-screen celebration for the program's turning points (see PipStory.milestone).
struct WatchMilestoneView: View {
    let line: PipLine
    let onContinue: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                PipView(mood: line.mood, motion: .cheer)
                    .frame(width: 84, height: 84)
                Text(line.title).font(.system(.title3, design: .rounded).weight(.heavy))
                    .multilineTextAlignment(.center)
                Text(line.message).font(.footnote).multilineTextAlignment(.center)
                Button(action: onContinue) {
                    Text("See my run").foregroundStyle(PipPalette.yellow)
                }
                .buttonStyle(.borderedProminent).tint(PipPalette.ink)
                    .padding(.top, 4)
            }
            .foregroundStyle(PipPalette.ink)
            .frame(maxWidth: .infinity)
        }
        .background(PipPalette.yellow.ignoresSafeArea())
    }
}
