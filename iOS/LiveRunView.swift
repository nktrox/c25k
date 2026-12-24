import SwiftUI

/// Full-screen live view of a run happening on the watch.
struct LiveRunView: View {
    @Environment(PhoneWorkout.self) private var workout
    @Environment(ProgressStore.self) private var store
    @State private var confirmEnd = false
    @State private var confirmSkip = false
    /// The run whose milestone moment has been shown and dismissed.
    @State private var celebrated: UUID?
    /// The larger of the side safe-area insets. On the iPhone Duo's inner screen the
    /// camera strip makes one side much deeper than the other; padding both sides by
    /// the larger keeps the run screen centred on the glass and clear of the strip.
    @State private var sideInset: CGFloat = 0

    var body: some View {
        NavigationStack {
            Group {
                if let record = workout.summary {
                    summary(record)
                } else if let status = workout.status, let plan = status.plan {
                    live(status, plan)
                } else if let day = workout.starting {
                    VStack(spacing: 16) {
                        ProgressView().controlSize(.large)
                        Text("Starting \(day.title) on your watch…").font(.headline)
                        Text("Keep your watch on and unlocked.").font(.footnote).foregroundStyle(.secondary)
                        Button("Cancel") { workout.dismiss() }
                            .buttonStyle(.bordered).controlSize(.large).tint(.primary)
                            .padding(.top, 8)
                        Text("If the run has already begun on your watch, end it there.")
                            .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                }
            }
            // A readable column on wide screens (the unfolded iPhone Duo).
            .frame(maxWidth: 560)
            .padding(.vertical, milestone == nil ? 16 : 0)
            .padding(.horizontal, sideInset + (milestone == nil ? 16 : 0))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea(.container, edges: .horizontal)
            .background { if milestone != nil { PipPalette.yellow.ignoresSafeArea() } }
            .background {
                Color.clear.onGeometryChange(for: CGFloat.self) {
                    max($0.safeAreaInsets.leading, $0.safeAreaInsets.trailing)
                } action: { sideInset = $0 }
            }
        }
        // The TabView's tint doesn't reach a full-screen cover.
        .tint(Color.appTint)
    }

    private func live(_ status: LiveStatus, _ plan: PlanDay) -> some View {
        let timeline = Timeline(plan: plan)
        return TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
            let pos = timeline.position(at: status.elapsed(at: ctx.date))
            let next = pos.index + 1 < plan.segments.count ? plan.segments[pos.index + 1] : nil
            VStack(spacing: 20) {
                VStack(spacing: 4) {
                    Text(plan.title).font(.subheadline).foregroundStyle(.secondary)
                    Text(status.paused ? "Paused" : pos.segment.kind.title)
                        .font(.largeTitle.bold())
                        .foregroundStyle(status.paused ? .yellow : pos.segment.kind.color)
                }

                ZStack {
                    Circle().stroke(pos.segment.kind.color.opacity(0.2), lineWidth: 18)
                    Circle().trim(from: 0, to: pos.progress)
                        .stroke(pos.segment.kind.color, style: StrokeStyle(lineWidth: 18, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text(Format.clock(Int(pos.segmentRemaining.rounded(.up))))
                        .font(.system(size: 72, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                }
                .frame(maxWidth: 280)

                if let next {
                    Text("Next: \(next.kind.title) \(Format.clock(next.seconds))")
                        .font(.headline).foregroundStyle(.secondary)
                }

                SegmentBar(segments: plan.segments).frame(height: 10)

                HStack {
                    metric("heart.fill", status.heartRate > 0 ? "\(Int(status.heartRate))" : "--", "bpm", .red)
                    metric("speedometer", Format.pace(status.pace, metric: store.settings.useMetric),
                           Format.paceUnit(metric: store.settings.useMetric), .orange)
                    metric("point.topleft.down.to.point.bottomright.curvepath",
                           Format.distanceValue(status.distance, metric: store.settings.useMetric),
                           Format.distanceUnit(metric: store.settings.useMetric), .blue)
                    metric("clock", Format.clock(Int(pos.totalRemaining)), "left", .secondary)
                }

                if workout.runningOnPhone {
                    Label("Running on this iPhone. You can lock it; cues keep playing.", systemImage: "iphone")
                        .font(.footnote).foregroundStyle(.secondary)
                }

                Spacer()

                HStack(spacing: 12) {
                    control("Skip", "forward.end.fill", .blue) { confirmSkip = true }
                        // Dialogs sit on their buttons so that on wide screens, where they
                        // become popovers, they point at the button. Same rule as the watch.
                        .confirmationDialog("Skip to the next segment?", isPresented: $confirmSkip, titleVisibility: .visible) {
                            Button("Skip") { workout.send(.skip) }
                        }
                    Button {
                        workout.send(status.paused ? .resume : .pause)
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: status.paused ? "play.fill" : "pause.fill").font(.title)
                            Text(status.paused ? "Resume" : "Pause").font(.headline)
                        }
                        .foregroundStyle(PipPalette.ink)
                        .frame(maxWidth: .infinity, minHeight: 72)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(PipPalette.yellow)
                    control("End", "xmark", .red) { confirmEnd = true }
                        .confirmationDialog("End this run?", isPresented: $confirmEnd, titleVisibility: .visible) {
                            Button("End run", role: .destructive) { workout.send(.end) }
                        } message: { Text("If you end before the cool-down finishes, it won't count as done.") }
                }
            }
        }
    }

    /// The milestone moment to show before the summary, if this run reached one.
    private var milestone: PipLine? {
        guard let r = workout.summary, celebrated != r.id else { return nil }
        return PipStory.milestone(for: r, records: store.records)
    }

    @ViewBuilder
    private func summary(_ r: RunRecord) -> some View {
        if let moment = milestone {
            PipMilestoneView(line: moment, dayTitle: r.planDay?.title ?? "") { celebrated = r.id }
        } else {
            summaryDetails(r)
        }
    }

    private func summaryDetails(_ r: RunRecord) -> some View {
        let pip = PipStory.reaction(to: r)
        return VStack(spacing: 12) {
            Spacer(minLength: 0)
            PipView(mood: pip.mood, motion: pip.mood == .cheering ? .cheer : .still)
                .frame(width: 96, height: 96)
                .padding(14)
                .background(PipPalette.yellow, in: Circle())
            Text(pip.title).font(.largeTitle.bold())
            Text(pip.message).multilineTextAlignment(.center)
            Text((r.planDay?.title ?? "") + (r.completed ? " · complete" : " · ended early"))
                .font(.subheadline).foregroundStyle(.secondary)
            VStack(spacing: 0) {
                row("Time", Format.clock(r.activeSeconds))
                if let d = r.distanceMeters {
                    row("Distance", Format.distance(d, metric: store.settings.useMetric))
                }
                if let hr = r.averageHeartRate { row("Avg heart rate", "\(Int(hr)) bpm") }
                if let next = store.nextDay { row("Next run", next.title, divider: false) }
            }
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20))
            .padding(.vertical, 8)
            Spacer(minLength: 0)
            // Pinned to the bottom, so it's in the same place whatever the stats show.
            Button { workout.dismiss() } label: { PipPrimaryLabel { Text("Done") } }
                .buttonStyle(.borderedProminent).tint(PipPalette.orange)
        }
    }

    private func row(_ label: String, _ value: String, divider: Bool = true) -> some View {
        VStack(spacing: 0) {
            LabeledContent(label, value: value)
                .padding(.horizontal, 16).padding(.vertical, 12)
            if divider { Divider().padding(.leading, 16) }
        }
    }

    private func metric(_ icon: String, _ value: String, _ unit: String, _ color: Color) -> some View {
        VStack(spacing: 2) {
            Image(systemName: icon).foregroundStyle(color)
            Text(value).font(.title3.weight(.semibold).monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(unit).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    /// A secondary run control: only the glyph is coloured; the label stays readable.
    private func control(_ title: String, _ icon: String, _ tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.title2).foregroundStyle(tint)
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
            }
            .frame(width: 84, height: 72)
        }
        .buttonStyle(.bordered)
        .tint(.secondary)
    }
}

/// Start button for the plan header and day screens. Starts where Settings › Run with
/// says; when that's the watch, a second button runs it on the iPhone instead. While the
/// watch app is missing, the main button says so.
struct StartRunButton: View {
    @Environment(PhoneWorkout.self) private var workout
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showInstallSteps = false
    let day: PlanDay

    var body: some View {
        let kind = workout.startButton
        VStack(spacing: 12) {
            mainButton(kind)
            if kind != .startOnPhone {
                Button {
                    Task { await workout.start(day, onWatch: false) }
                } label: {
                    Label("Run with iPhone only", systemImage: "iphone").labelStyle(CenteredTitleLabel())
                        .font(.body.weight(.semibold))
                        .frame(minHeight: 44)
                }
                .buttonStyle(.bordered)
                .tint(.primary)
            }
        }
        .disabled(workout.isPresenting)
        .sheet(isPresented: $showInstallSteps) { WatchInstallSteps() }
        .onChange(of: kind) { _, new in if new != .install { showInstallSteps = false } }
        // iOS says when the watch app arrives; checking too covers a missed call, and
        // moves on from waiting to the install steps.
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            workout.checkWatchApp()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                if case .missing = workout.watchApp { workout.checkWatchApp() }
            }
        }
    }

    @ViewBuilder private func mainButton(_ kind: WatchStart.Button) -> some View {
        switch kind {
        case .startOnPhone, .startOnWatch:
            let onWatch = kind == .startOnWatch
            Button {
                Task { await workout.start(day, onWatch: onWatch) }
            } label: {
                PipPrimaryLabel {
                    Label(onWatch ? "Start on Apple Watch" : "Start run", systemImage: onWatch ? "applewatch" : "figure.run")
                        .labelStyle(CenteredTitleLabel())
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(PipPalette.orange)
        case .waiting:
            // Not a disabled button: those dim their text too far to read easily.
            Label { Text("Waiting for watch app…") } icon: { ProgressView().tint(.secondary) }
                .labelStyle(CenteredTitleLabel())
                .font(.headline)
                .foregroundStyle(.secondary)
                .frame(minHeight: 50)
                .padding(.vertical, 7)
                .background(Color(.tertiarySystemFill), in: Capsule())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Waiting for watch app")
        case .install:
            Button { showInstallSteps = true } label: {
                Label("Install on Apple Watch", systemImage: "applewatch")
                    .labelStyle(CenteredTitleLabel())
                    .font(.headline)
                    .frame(minHeight: 50)
                    .overlay(alignment: .trailing) {
                        if !typeSize.isAccessibilitySize {
                            Image(systemName: "chevron.right").font(.footnote.weight(.bold)).accessibilityHidden(true)
                        }
                    }
            }
            .buttonStyle(.bordered)
            .tint(Color.appTint)
            .accessibilityHint("Shows how to install it")
        }
    }
}

/// How to put Hello 5K on the watch by hand. An iPhone app can't install it itself.
struct WatchInstallSteps: View {
    @Environment(\.dismiss) private var dismiss
    private let steps: [LocalizedStringKey] = [
        "Open the **Watch** app on this iPhone.", "Scroll down to **Hello 5K**.", "Tap **Install**.",
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Install on Apple Watch").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                ForEach(steps.indices, id: \.self) { i in
                    HStack(spacing: 14) {
                        Text("\(i + 1)").font(.subheadline.bold()).foregroundStyle(PipPalette.ink)
                            .frame(minWidth: 28, minHeight: 28)
                            .background(PipPalette.orange, in: Circle())
                        Text(steps[i])
                    }
                    .accessibilityElement(children: .combine)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Keep your watch nearby. You can start as soon as it's installed.")
                    Text("Not using a watch? Choose “iPhone only” in Settings › Run with.")
                }
                .font(.footnote).foregroundStyle(.secondary)
                Button { dismiss() } label: {
                    Text("Done").font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered).tint(.primary)
            }
            .padding(24)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

/// For full-width buttons: the title sits in the exact centre and the icon hangs just to
/// its left. Centring icon and title together pushes the title off to the right.
/// At the accessibility text sizes the title needs the whole width, so there's no icon.
struct CenteredTitleLabel: LabelStyle {
    @Environment(\.dynamicTypeSize) private var typeSize

    func makeBody(configuration: Configuration) -> some View {
        configuration.title
            .multilineTextAlignment(.center)
            .overlay(alignment: .leading) {
                // Hidden rather than left out: an `if` here would lose the alignment guide.
                configuration.icon
                    .opacity(typeSize.isAccessibilitySize ? 0 : 1)
                    .alignmentGuide(.leading) { $0[.trailing] + 8 }
            }
            .frame(maxWidth: .infinity)
    }
}

/// Full-screen celebration for the program's turning points (see PipStory.milestone).
struct PipMilestoneView: View {
    let line: PipLine
    let dayTitle: String
    let onContinue: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            PipView(mood: line.mood, motion: .cheer)
                .frame(width: 220, height: 220)
            Text(line.title).font(.system(size: 40, weight: .heavy, design: .rounded))
                .multilineTextAlignment(.center)
            Text(line.message).font(.title3).multilineTextAlignment(.center)
            Text(dayTitle).font(.subheadline.weight(.semibold)).opacity(0.7)
            Spacer()
            Button(action: onContinue) {
                Text("See my run").font(.headline).foregroundStyle(PipPalette.yellow)
                    .frame(maxWidth: .infinity, minHeight: 50)
            }
            .buttonStyle(.borderedProminent)
            .tint(PipPalette.ink)
        }
        .foregroundStyle(PipPalette.ink)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(PipPalette.yellow.ignoresSafeArea())
    }
}
