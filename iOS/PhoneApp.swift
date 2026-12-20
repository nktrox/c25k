import SwiftUI

final class PhoneAppDelegate: NSObject, UIApplicationDelegate {
    /// Here rather than in a view, so a run also carries on after a background relaunch.
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        PhoneWorkout.shared.recoverIfNeeded()
        return true
    }
}

@main
struct C25KPhoneApp: App {
    @UIApplicationDelegateAdaptor private var delegate: PhoneAppDelegate
    @State private var store = ProgressStore.shared
    @State private var workout = PhoneWorkout.shared
    /// Simulator testing: `-tab 2` opens Settings.
    @State private var tab = UserDefaults.standard.integer(forKey: "tab")

    var body: some Scene {
        WindowGroup {
            TabView(selection: $tab) {
                Tab("Plan", systemImage: "calendar", value: 0) { NavigationStack { PlanView() } }
                Tab("History", systemImage: "clock.arrow.circlepath", value: 1) { NavigationStack { HistoryView() } }
                Tab("Settings", systemImage: "gearshape", value: 2) { NavigationStack { SettingsView() } }
            }
            .tint(Color.appTint)
            .modifier(AsksForRating())
            .environment(store)
            .environment(workout)
            .fullScreenCover(isPresented: .constant(workout.isPresenting)) {
                LiveRunView().environment(store).environment(workout)
            }
            .alert("Couldn't start run", isPresented: Binding(
                get: { workout.errorMessage != nil }, set: { if !$0 { workout.errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(workout.errorMessage ?? "") }
            .task {
                #if DEBUG
                workout.showDemoIfRequested()
                if UserDefaults.standard.string(forKey: "phoneRun") != nil {
                    workout.startPhoneRunIfRequested()
                    return
                }
                // `-noAuth 1` skips the Health prompt.
                if UserDefaults.standard.bool(forKey: "noAuth") { return }
                #endif
                await workout.requestAuthorization()
            }
        }
    }
}

extension Color {
    /// The app's tint, used for text and links. Pip orange is too light to read as text
    /// on white (about 2.3:1), so light mode uses a deeper orange (about 4.6:1).
    static let appTint = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(PipPalette.orange)
            : UIColor(red: 0.769, green: 0.314, blue: 0.039, alpha: 1)   // #c4500a
    })
}

extension ProgressStore {
    /// Completed runs for a day that were actually run, rather than marked done by hand.
    func recordedRuns(for day: PlanDay) -> Int {
        records.filter { $0.dayID == day.id && $0.completed && $0.source != .manual }.count
    }
}

/// "Not done" deletes the day's completed runs. A day only marked done by hand goes
/// straight away; one with real runs asks first, since those can't be brought back.
struct NotDoneConfirmation: ViewModifier {
    @Environment(ProgressStore.self) private var store
    let day: PlanDay
    @Binding var pending: PlanDay?

    func body(content: Content) -> some View {
        let runs = store.recordedRuns(for: day)
        content.confirmationDialog(
            "Mark \(day.title) as not done?",
            isPresented: Binding(get: { pending == day }, set: { if !$0 { pending = nil } }),
            titleVisibility: .visible
        ) {
            Button(runs == 1 ? "Delete run" : "Delete \(runs) runs", role: .destructive) { store.markNotDone(day) }
        } message: {
            Text(runs == 1
                 ? "This deletes the run you recorded from History, on your iPhone, watch and iCloud."
                 : "This deletes the \(runs) runs you recorded from History, on your iPhone, watch and iCloud.")
        }
    }
}

extension View {
    func notDoneConfirmation(for day: PlanDay, pending: Binding<PlanDay?>) -> some View {
        modifier(NotDoneConfirmation(day: day, pending: pending))
    }
}

extension ProgressStore {
    /// Marks a day not done, or asks first (via `pending`) when that would delete real runs.
    func requestNotDone(_ day: PlanDay, pending: inout PlanDay?) {
        if recordedRuns(for: day) > 0 { pending = day } else { markNotDone(day) }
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
}

/// Keeps lists to a comfortable column on wide screens (the unfolded iPhone Duo) by
/// widening the side margins; on narrower screens it adds nothing.
struct ReadableWidth: ViewModifier {
    var maxWidth: CGFloat = 640
    @State private var width: CGFloat = 0

    func body(content: Content) -> some View {
        content
            // nil keeps the system's own margins; only override when they'd be wider.
            .contentMargins(.horizontal, width > maxWidth + 40 ? (width - maxWidth) / 2 : nil,
                            for: .scrollContent)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

extension View {
    func readableWidth() -> some View { modifier(ReadableWidth()) }
}

// MARK: Plan

/// Home: Pip, the next run, this week's three days, and a way into the full plan.
struct PlanView: View {
    @Environment(ProgressStore.self) private var store
    @Environment(PhoneWorkout.self) private var workout
    @State private var showFullPlan = false

    var body: some View {
        List {
            Section {
                PipCard()
            }
            .listRowBackground(PipPalette.yellow)
            Section {
                UpNextCard()
            } footer: {
                if store.nextDay != nil, workout.startsOnWatch {
                    Text("Or start it from the watch when you leave your phone at home.")
                }
            }
            if store.nextDay != nil {
                let week = store.currentWeek
                Section {
                    ForEach(C25KPlan.days.filter { $0.week == week }) { day in
                        PlanDayLink(day: day) { WeekDayRow(day: day) }
                    }
                } header: {
                    WeekHeader(week: week, title: "Week \(week) of 9")
                }
            }
            Section {
                Button { showFullPlan = true } label: {
                    HStack {
                        FullPlanRow()
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(.isButton)
            }
        }
        .navigationDestination(isPresented: $showFullPlan) { FullPlanView() }
        #if DEBUG
        // Simulator testing: `-fullPlan 1` opens the full plan.
        .task { if UserDefaults.standard.bool(forKey: "fullPlan") { showFullPlan = true } }
        #endif
        .navigationTitle("Hello 5K")
        .readableWidth()
    }
}

/// The next run: what it is, its shape, and the Start buttons. Once the plan is finished,
/// the same "Program complete" message as before, with no Start button.
struct UpNextCard: View {
    @Environment(ProgressStore.self) private var store

    var body: some View {
        if let next = store.nextDay {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Up next")
                    Spacer()
                    Text(Format.clock(next.totalSeconds)).monospacedDigit()
                }
                .font(.caption).foregroundStyle(.secondary)
                Text(next.title).font(.title3.bold())
                DayStrip(segments: next.segments, height: 22)
                    .padding(.top, 6)
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Up next: \(next.spokenTitle). \(next.summary). \(Format.spoken(next.totalSeconds)).")
            .listRowSeparator(.hidden)
            StartRunButton(day: next)
                .listRowSeparator(.hidden)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Text("Program complete 🎉").font(.title3.bold())
                Text("You can run 5K. Keep it going!").font(.footnote)
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
        }
    }
}

/// "Week 3 of 9" with "2 of 3 done" beside it (below it at the largest text sizes).
struct WeekHeader: View {
    @Environment(ProgressStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize
    let week: Int
    let title: String

    var body: some View {
        let done = store.doneCount(inWeek: week)
        let count = done == 3 ? "Done" : "\(done) of 3 done"
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        layout {
            Text(title)
            if !typeSize.isAccessibilitySize { Spacer() }
            Text(count).textCase(nil).fontWeight(.regular)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(done) of 3 runs done")
    }
}

/// A day of this week on home: the interval text, plus when it was done.
struct WeekDayRow: View {
    @Environment(ProgressStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize
    let day: PlanDay

    var body: some View {
        let done = store.isDone(day)
        let isNext = store.nextDay == day
        HStack(spacing: 12) {
            Image(systemName: done ? "checkmark.circle.fill" : (isNext ? "play.circle.fill" : "circle"))
                .foregroundStyle(done ? Color.green : (isNext ? Color.appTint : Color.secondary))
                .font(.title3)
            VStack(alignment: .leading, spacing: 3) {
                let time = Text(Format.clock(day.totalSeconds)).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                if typeSize.isAccessibilitySize {
                    Text("Day \(day.day)").font(.body.weight(.medium))
                    time
                } else {
                    HStack {
                        Text("Day \(day.day)").font(.body.weight(.medium))
                        Spacer()
                        time
                    }
                }
                DayStrip(segments: day.segments).padding(.vertical, 2)
                if let doneLine { Text(doneLine).font(.caption).foregroundStyle(.secondary) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(["Day \(day.day)", doneLine ?? (isNext ? "up next" : nil), day.summary,
                             Format.spoken(day.totalSeconds)].compactMap { $0 }.joined(separator: ", "))
    }

    /// "Done Mon, Dec 14", "Marked done", or "Done 2 times · last Fri, Dec 11".
    private var doneLine: String? {
        guard let last = store.lastCompleted(for: day) else { return nil }
        if last.manualOnly { return "Marked done" }
        let date = last.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        return last.count > 1 ? "Done \(last.count) times · last \(date)" : "Done \(date)"
    }
}

/// A plan day's row: opens the day, and swipes to mark it done or not done. Shared by
/// home and the full plan.
struct PlanDayLink<Label: View>: View {
    @Environment(ProgressStore.self) private var store
    let day: PlanDay
    @ViewBuilder var label: Label
    @State private var pendingNotDone: PlanDay?

    var body: some View {
        NavigationLink { DayDetailView(day: day) } label: { label }
            .swipeActions {
                if store.isDone(day) {
                    Button("Not done", systemImage: "arrow.uturn.backward") {
                        store.requestNotDone(day, pending: &pendingNotDone)
                    }
                    .tint(.red)
                } else {
                    Button("Done", systemImage: "checkmark") { store.markDone(day) }.tint(.green)
                }
            }
            .notDoneConfirmation(for: day, pending: $pendingNotDone)
    }
}

/// How much of the plan is done, as a ring.
struct ProgressRing: View {
    let done: Int
    var lineWidth: CGFloat = 10
    var showsCount = true

    var body: some View {
        let total = C25KPlan.days.count
        ZStack {
            Circle().stroke(PipPalette.orange.opacity(0.2), lineWidth: lineWidth)
            Circle().trim(from: 0, to: Double(done) / Double(total))
                .stroke(PipPalette.orange, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if showsCount { Text("\(done)/\(total)").font(.headline.monospacedDigit()) }
        }
        .accessibilityHidden(true)
    }
}

/// Home's way into the full plan, with a small ring of progress.
struct FullPlanRow: View {
    @Environment(ProgressStore.self) private var store

    var body: some View {
        let done = store.completedCount, total = C25KPlan.days.count
        let detail = done == 0 ? "\(total) runs over 9 weeks"
            : done == total ? "All \(total) runs done · run any day again"
            : "\(done) of \(total) runs done"
        HStack(spacing: 14) {
            ProgressRing(done: done, lineWidth: 5, showsCount: false)
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text("Full plan").font(.body.weight(.medium))
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Full plan. \(detail).")
    }
}

/// All 27 days, opened at the current week.
struct FullPlanView: View {
    @Environment(ProgressStore.self) private var store

    var body: some View {
        let done = store.completedCount, total = C25KPlan.days.count
        ScrollViewReader { proxy in
            List {
                Section {
                    HStack(spacing: 16) {
                        ProgressRing(done: done).frame(width: 72, height: 72)
                        VStack(alignment: .leading, spacing: 4) {
                            if store.nextDay == nil {
                                Text("Program complete 🎉").font(.title3.bold())
                                Text("\(done) of \(total) runs done").font(.footnote).foregroundStyle(.secondary)
                            } else {
                                Text("\(done) of \(total) runs done").font(.title3.bold())
                                Text("Week \(store.currentWeek) of 9 · \(total - done) runs to go")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.vertical, 6)
                    .accessibilityElement(children: .combine)
                }
                ForEach(1...9, id: \.self) { week in
                    Section {
                        ForEach(C25KPlan.days.filter { $0.week == week }) { day in
                            PlanDayLink(day: day) { DayRow(day: day) }
                                .id(day.id)
                        }
                    } header: {
                        WeekHeader(week: week, title: "Week \(week)")
                    } footer: {
                        if week == 9 {
                            Text("Tap a day to see it, start it or run it again. Swipe a day to mark it done or not done.")
                        }
                    }
                }
            }
            .task {
                // Opens at the current week, with the end of the week before showing so its
                // heading isn't under the title. Earlier weeks are a scroll up. Waits a moment
                // first: scrolling a list before its rows are measured can overshoot to the end.
                guard store.currentWeek > 1 else { return }
                try? await Task.sleep(for: .milliseconds(100))
                proxy.scrollTo("w\(store.currentWeek - 1)d3", anchor: .top)
            }
        }
        .navigationTitle("Full plan")
        .readableWidth()
    }
}

/// Pip's greeting at the top of the plan: changes with where you are in the program.
struct PipCard: View {
    @Environment(ProgressStore.self) private var store

    var body: some View {
        let line = PipStory.greeting(next: store.nextDay, records: store.records)
        HStack(spacing: 14) {
            PipView(mood: line.mood, motion: line.mood == .cheering ? .cheer : .run)
                .frame(width: 84, height: 84)
            VStack(alignment: .leading, spacing: 4) {
                Text(line.title).font(.title3.bold())
                Text(line.message).font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(PipPalette.ink)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Pip says: \(line.title). \(line.message)")
    }
}

struct DayRow: View {
    @Environment(ProgressStore.self) private var store
    let day: PlanDay

    var body: some View {
        HStack {
            Image(systemName: store.isDone(day) ? "checkmark.circle.fill" : (store.nextDay == day ? "play.circle.fill" : "circle"))
                .foregroundStyle(store.isDone(day) ? Color.green : (store.nextDay == day ? Color.appTint : Color.secondary))
                .font(.title3)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Day \(day.day)").font(.body.weight(.medium))
                    Spacer()
                    Text(Format.clock(day.totalSeconds)).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                }
                DayStrip(segments: day.segments).padding(.vertical, 2)
            }
        }
    }
}

/// A day as one picture: its segments to scale, each run labelled with its minutes
/// ("3 min", or "3" where that's all that fits). Warm-up, walks and cool-down are the
/// unlabelled cyan and green between. VoiceOver reads the day's summary instead.
struct DayStrip: View {
    let segments: [Segment]
    var baseHeight: CGFloat = 18
    /// Grows with the text size, so the labels still fit.
    @ScaledMetric(relativeTo: .caption2) private var scale: CGFloat = 1

    init(segments: [Segment], height: CGFloat = 18) {
        self.segments = segments
        baseHeight = height
    }

    private var height: CGFloat { baseHeight * scale }

    var body: some View {
        GeometryReader { geo in
            let total = Double(segments.reduce(0) { $0 + $1.seconds })
            let gap: CGFloat = 1.5
            let width = { (s: Segment) in max(1, (geo.size.width + gap) * Double(s.seconds) / total - gap) }
            // "min" on every run or on none, so one strip doesn't mix "3" and "5 min".
            let withUnit = segments.filter(\.kind.isRun).allSatisfy { RunMinutes.fits("\(Format.minutes($0.seconds)) min", in: width($0)) }
            HStack(spacing: gap) {
                ForEach(Array(segments.enumerated()), id: \.offset) { _, s in
                    s.kind.color
                        .frame(width: width(s))
                        .overlay { if s.kind.isRun { RunMinutes(seconds: s.seconds, withUnit: withUnit) } }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: height / 3, style: .continuous))
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// A run's length inside its segment, as long as fits.
private struct RunMinutes: View {
    let seconds: Int
    let withUnit: Bool

    static let font = Font.system(.caption2, design: .rounded, weight: .bold).monospacedDigit()

    /// Whether the label fits a segment this wide, with a little room either side.
    static func fits(_ text: String, in width: CGFloat) -> Bool {
        let base = UIFont.preferredFont(forTextStyle: .caption2)
        let bold = UIFont.systemFont(ofSize: base.pointSize, weight: .bold)
        let font = bold.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: 0) } ?? bold
        return (text as NSString).size(withAttributes: [.font: font]).width + 4 <= width
    }

    var body: some View {
        let m = Format.minutes(seconds)
        ViewThatFits(in: .horizontal) {
            if withUnit { Text("\(m) min") }
            Text(m)
            Color.clear
        }
        .font(Self.font)
        .foregroundStyle(PipPalette.ink)
        .lineLimit(1)
        .padding(.horizontal, 1)
    }
}

/// Proportional colored bar of a day's segments.
struct SegmentBar: View {
    let segments: [Segment]

    var body: some View {
        GeometryReader { geo in
            let total = Double(segments.reduce(0) { $0 + $1.seconds })
            HStack(spacing: 1) {
                ForEach(Array(segments.enumerated()), id: \.offset) { _, s in
                    s.kind.color.frame(width: max(1, geo.size.width * Double(s.seconds) / total - 1))
                }
            }
            .clipShape(Capsule())
        }
    }
}

struct DayDetailView: View {
    @Environment(ProgressStore.self) private var store
    let day: PlanDay
    @State private var pendingNotDone: PlanDay?

    var body: some View {
        List {
            Section {
                DayStrip(segments: day.segments, height: 24)
                LabeledContent("Total", value: Format.clock(day.totalSeconds))
                LabeledContent("Running", value: Format.clock(day.runSeconds))
            }
            Section("Segments") {
                ForEach(Array(day.segments.enumerated()), id: \.offset) { _, s in
                    HStack {
                        Circle().fill(s.kind.color).frame(width: 10)
                        Text(s.kind.title)
                        Spacer()
                        Text(Format.clock(s.seconds)).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
            }
            let runs = store.records.filter { $0.dayID == day.id }
            if !runs.isEmpty {
                Section("Your runs") { ForEach(runs) { RecordRow(record: $0) } }
            }
            Section {
                StartRunButton(day: day)
            }
        }
        .navigationTitle(day.title)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                // Kept out of the way of Start: marking by hand is the rare case.
                Menu("More", systemImage: "ellipsis") {
                    if store.isDone(day) {
                        Button("Mark as not done", systemImage: "arrow.uturn.backward", role: .destructive) {
                            store.requestNotDone(day, pending: &pendingNotDone)
                        }
                    } else {
                        Button("Mark as done", systemImage: "checkmark") { store.markDone(day) }
                    }
                }
                .notDoneConfirmation(for: day, pending: $pendingNotDone)
            }
        }
        .readableWidth()
    }
}

// MARK: History

struct HistoryView: View {
    @Environment(ProgressStore.self) private var store

    var body: some View {
        List {
            ForEach(store.records) { RecordRow(record: $0, showDay: true) }
                .onDelete { idx in idx.map { store.records[$0] }.forEach(store.delete) }
        }
        .overlay {
            if store.records.isEmpty {
                ContentUnavailableView("No runs yet", systemImage: "figure.run",
                                       description: Text("Runs you finish on your iPhone or Apple Watch show up here."))
            }
        }
        .navigationTitle("History")
        .readableWidth()
    }
}

struct RecordRow: View {
    @Environment(ProgressStore.self) private var store
    let record: RunRecord
    var showDay = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                if showDay { Text(record.planDay?.title ?? record.dayID).font(.body.weight(.medium)) }
                if !record.completed { Text("ENDED EARLY").font(.caption2.bold()).foregroundStyle(.yellow) }
                if record.source == .manual { Text("MANUAL").font(.caption2.bold()).foregroundStyle(.secondary) }
                Spacer()
                Text(record.date, format: .dateTime.month().day().hour().minute())
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 14) {
                Label(Format.clock(record.activeSeconds), systemImage: "clock")
                if let d = record.distanceMeters {
                    Label(Format.distance(d, metric: store.settings.useMetric), systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                }
                if let hr = record.averageHeartRate { Label("\(Int(hr))", systemImage: "heart.fill") }
            }
            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            .labelStyle(CompactLabel())
        }
    }
}

/// Icon right next to its value. The default label style in a list lines titles up in a
/// column after a fixed-width icon slot, which leaves a wide gap for small captions.
struct CompactLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) { configuration.icon; configuration.title }
    }
}

// MARK: Settings

/// Plays the sample cue, and while it plays offers to stop it.
struct SampleCueButton: View {
    private let preview = VoicePreview.shared

    var body: some View {
        Button(preview.isPlaying ? "Stop sample cue" : "Play sample cue",
               systemImage: preview.isPlaying ? "stop.circle" : "play.circle") { preview.toggle() }
    }
}

/// One-line notes under Settings, describing only the current choice. The fuller story is
/// on the help page.
extension RunDevice {
    var note: String? {
        switch self {
        case .auto: nil
        case .watch: nil
        case .phone: "Uses GPS for distance. Heart rate needs AirPods or Beats that measure it."
        }
    }
}

extension Settings {
    var voiceNote: String {
        switch voiceCueLevel {
        case .off: "Nothing is spoken."
        case .reduced: "Only says when to run, walk, warm up and cool down."
        case .on: motivation ? "Every cue, with Pip's encouragement in between." : "Every cue, without Pip's encouragement."
        }
    }
}

struct SettingsView: View {
    @Environment(ProgressStore.self) private var store
    @State private var confirmReset = false
    @State private var coffeePage: URL?

    var body: some View {
        @Bindable var store = store
        ScrollViewReader { proxy in
        Form {
            Section {
                Picker("Run with", selection: $store.settings.runOn) {
                    ForEach(RunDevice.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Toggle("Use kilometres", isOn: $store.settings.useMetric)
            } header: { Text("Running") } footer: {
                if let note = store.settings.runOn.note { Text(note) }
            }
            Section {
                Picker("Voice cues", selection: $store.settings.voiceCueLevel) {
                    ForEach(VoiceCues.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Toggle("Motivation", isOn: $store.settings.motivation)
                    .disabled(store.settings.voiceCueLevel != .on)
                Picker("Speak cues on", selection: $store.settings.cueOutput) {
                    ForEach(CueOutput.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                SampleCueButton()
            } header: { Text("Voice") } footer: {
                Text(store.settings.voiceNote)
            }
            Section {
                Toggle("Haptics", isOn: $store.settings.haptics)
            } header: { Text("Apple Watch") }
            Section {
                Toggle("Sync with iCloud", isOn: $store.iCloudSyncEnabled)
            } header: { Text("iCloud") } footer: {
                Text("Restores your runs on a new iPhone.")
            }
            Section("About") {
                Link("Help and support", destination: URL(string: "https://nktrox.github.io/hello5k/")!)
                Link("Privacy policy", destination: URL(string: "https://nktrox.github.io/hello5k/privacy.html")!)
                if let coffeePage {
                    Link("Buy me a coffee ☕", destination: coffeePage)
                }
            }
            Section {
                Button("Reset all progress", role: .destructive) { confirmReset = true }
                    .id("reset")
                    // On the button, so that where the dialog is a popover it points here.
                    .confirmationDialog("Reset all progress?", isPresented: $confirmReset, titleVisibility: .visible) {
                        Button("Reset", role: .destructive) { store.resetAll() }
                    } message: { Text("This clears every completed run on your iPhone, watch and iCloud.") }
            } footer: {
                Text("\(Format.appVersion) · Pip's voice is AI-generated.")
            }
        }
        #if DEBUG
        // Simulator testing: `-settingsBottom 1` scrolls to the end.
        .task {
            guard UserDefaults.standard.bool(forKey: "settingsBottom") else { return }
            try? await Task.sleep(for: .seconds(1.5))
            withAnimation { proxy.scrollTo("reset", anchor: .bottom) }
        }
        #endif
        }
        .navigationTitle("Settings")
        .readableWidth()
        .task { coffeePage = await CoffeeLink.pageToShow() }
    }
}
