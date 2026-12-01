import SwiftUI

/// Full-screen live view of a run happening on the watch.
struct LiveRunView: View {
    @Environment(PhoneWorkout.self) private var workout
    @Environment(ProgressStore.self) private var store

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
                    }
                }
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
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
                    metric("point.topleft.down.to.point.bottomright.curvepath",
                           Format.distance(status.distance, metric: store.settings.useMetric), "", .blue)
                    metric("clock", Format.clock(Int(pos.totalRemaining)), "left", .secondary)
                }

                Spacer()

                HStack(spacing: 12) {
                    control(status.paused ? "Resume" : "Pause", status.paused ? "play.fill" : "pause.fill", .yellow) {
                        workout.send(status.paused ? .resume : .pause)
                    }
                    control("Skip", "forward.end.fill", .blue) { workout.send(.skip) }
                    control("End", "xmark", .red) { workout.send(.end) }
                }
            }
        }
    }

    private func summary(_ r: RunRecord) -> some View {
        VStack(spacing: 16) {
            Image(systemName: r.completed ? "checkmark.seal.fill" : "flag.checkered")
                .font(.system(size: 64)).foregroundStyle(r.completed ? .green : .yellow)
            Text(r.completed ? "Run complete!" : "Run ended").font(.largeTitle.bold())
            Text(r.planDay?.title ?? "").foregroundStyle(.secondary)
            Form {
                LabeledContent("Time", value: Format.clock(r.activeSeconds))
                if let d = r.distanceMeters {
                    LabeledContent("Distance", value: Format.distance(d, metric: store.settings.useMetric))
                }
                if let hr = r.averageHeartRate { LabeledContent("Avg heart rate", value: "\(Int(hr)) bpm") }
                if let next = store.nextDay { LabeledContent("Next run", value: next.title) }
            }
            .scrollDisabled(true)
            .frame(maxHeight: 240)
            Button("Done") { workout.dismiss() }
                .buttonStyle(.borderedProminent).controlSize(.large)
        }
    }

    private func metric(_ icon: String, _ value: String, _ unit: String, _ color: Color) -> some View {
        VStack(spacing: 2) {
            Image(systemName: icon).foregroundStyle(color)
            Text(value).font(.title3.weight(.semibold).monospacedDigit())
            Text(unit).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func control(_ title: String, _ icon: String, _ tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) { Image(systemName: icon).font(.title2); Text(title).font(.caption) }
                .frame(maxWidth: .infinity, minHeight: 64)
        }
        .buttonStyle(.bordered)
        .tint(tint)
    }
}

/// "Start on Apple Watch" button used on the plan header and day screens.
struct StartRunButton: View {
    @Environment(PhoneWorkout.self) private var workout
    let day: PlanDay

    var body: some View {
        Button {
            Task { await workout.start(day) }
        } label: {
            Label("Start on Apple Watch", systemImage: "applewatch")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .disabled(workout.isPresenting)
    }
}
