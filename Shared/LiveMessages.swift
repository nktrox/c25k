import Foundation

/// Messages exchanged over the mirrored HKWorkoutSession while a run is live.
/// The watch is always the source of truth for timing; the phone renders and controls.
enum RemoteCommand: String, Codable, Sendable { case pause, resume, skip, end }

struct LiveStatus: Codable, Equatable, Sendable {
    var dayID: String
    var paused: Bool
    /// Active seconds accumulated before `resumedAt`.
    var accumulated: Double
    /// When the current running stretch began (nil while paused).
    var resumedAt: Date?
    var heartRate: Double
    var distance: Double

    var plan: PlanDay? { C25KPlan.day(id: dayID) }

    func elapsed(at date: Date) -> Double {
        accumulated + (resumedAt.map { date.timeIntervalSince($0) } ?? 0)
    }
}

enum LiveMessage: Codable, Sendable {
    case status(LiveStatus)
    case cue(String)
    case finished(RunRecord)
    case command(RemoteCommand)

    var data: Data { (try? JSONEncoder().encode(self)) ?? Data() }
    init?(data: Data) {
        guard let m = try? JSONDecoder().decode(LiveMessage.self, from: data) else { return nil }
        self = m
    }
}

/// Where spoken cues play when the phone is connected to a live run.
enum CueOutput: String, Codable, CaseIterable, Sendable {
    case auto, watch, phone

    var label: String {
        switch self {
        case .auto: "Device I start on"
        case .watch: "Watch"
        case .phone: "iPhone"
        }
    }
}
