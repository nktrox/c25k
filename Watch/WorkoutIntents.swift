import AppIntents

// Apple Watch Ultra Action button. Settings › Action Button › Workout › Hello 5K makes a
// press start the next planned run; pressing the Action and side buttons together
// pauses and resumes it.

enum C25KWorkoutStyle: String, AppEnum {
    case nextRun

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Hello 5K Run"
    static let caseDisplayRepresentations: [C25KWorkoutStyle: DisplayRepresentation] = [
        .nextRun: "Next Run",
    ]
}

struct StartC25KRunIntent: StartWorkoutIntent {
    static let title: LocalizedStringResource = "Start Hello 5K Run"

    @Parameter(title: "Workout")
    var workoutStyle: C25KWorkoutStyle

    static var suggestedWorkouts: [StartC25KRunIntent] { [StartC25KRunIntent(style: .nextRun)] }

    var displayRepresentation: DisplayRepresentation { "Next Hello 5K Run" }

    init() {}

    func perform() async throws -> some IntentResult {
        await MainActor.run { WorkoutManager.shared.startNext() }
        return .result()
    }
}

struct PauseC25KRunIntent: PauseWorkoutIntent {
    static let title: LocalizedStringResource = "Pause Hello 5K Run"

    func perform() async throws -> some IntentResult {
        await MainActor.run { WorkoutManager.shared.pause() }
        return .result()
    }
}

struct ResumeC25KRunIntent: ResumeWorkoutIntent {
    static let title: LocalizedStringResource = "Resume Hello 5K Run"

    func perform() async throws -> some IntentResult {
        await MainActor.run { WorkoutManager.shared.resume() }
        return .result()
    }
}
