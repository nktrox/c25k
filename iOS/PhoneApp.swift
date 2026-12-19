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

struct PlanView: View {
    @Environment(ProgressStore.self) private var store
    @State private var pendingNotDone: PlanDay?

    var body: some View {
        List {
            Section {
                PipCard()
            }
            .listRowBackground(PipPalette.yellow)
            Section {
                ProgressHeader()
            }
            ForEach(1...9, id: \.self) { week in
                Section("Week \(week)") {
                    ForEach(C25KPlan.days.filter { $0.week == week }) { day in
                        NavigationLink { DayDetailView(day: day) } label: { DayRow(day: day) }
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
            }
        }
        .navigationTitle("Hello 5K")
        .readableWidth()
    }
}

struct ProgressHeader: View {
    @Environment(ProgressStore.self) private var store
    @Environment(PhoneWorkout.self) private var workout

    var body: some View {
        let total = C25KPlan.days.count
        HStack(spacing: 16) {
            ZStack {
                Circle().stroke(.orange.opacity(0.2), lineWidth: 10)
                Circle().trim(from: 0, to: Double(store.completedCount) / Double(total))
                    .stroke(.orange, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(store.completedCount)/\(total)").font(.headline.monospacedDigit())
            }
            .frame(width: 72, height: 72)
            VStack(alignment: .leading, spacing: 4) {
                if let next = store.nextDay {
                    Text("Up next").font(.caption).foregroundStyle(.secondary)
                    Text(next.title).font(.title3.bold())
                    Text(next.summary).font(.footnote).foregroundStyle(.secondary)
                } else {
                    Text("Program complete 🎉").font(.title3.bold())
                    Text("You can run 5K. Keep it going!").font(.footnote)
                }
            }
        }
        .padding(.vertical, 6)
        .listRowSeparator(.hidden)
        if let next = store.nextDay {
            StartRunButton(day: next)
                .listRowSeparator(.hidden)
            if workout.startsOnWatch {
                Text("Or start it from the watch when you leave your phone at home.")
                    .font(.caption2).foregroundStyle(.secondary)
                    .listRowSeparator(.hidden)
            }
        }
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
                .foregroundStyle(store.isDone(day) ? .green : (store.nextDay == day ? .orange : .secondary))
                .font(.title3)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Day \(day.day)").font(.body.weight(.medium))
                    Spacer()
                    Text(Format.clock(day.totalSeconds)).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                }
                SegmentBar(segments: day.segments).frame(height: 6)
                Text(day.summary).font(.caption).foregroundStyle(.secondary)
            }
        }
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
                SegmentBar(segments: day.segments).frame(height: 14)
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

extension AudioRoute {
    var note: String {
        switch self {
        case .prompts: "Lowers your music while a cue plays. If cues come from the watch speaker, choose Headphones only."
        case .headphones: "Sends cues to your Bluetooth headphones, and pauses other audio during the run."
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
                Picker("Audio on watch", selection: $store.settings.audioRoute) {
                    ForEach(AudioRoute.allCases, id: \.self) { Text($0.label).tag($0) }
                }
            } header: { Text("Apple Watch") } footer: {
                Text(store.settings.audioRoute.note)
            }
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
