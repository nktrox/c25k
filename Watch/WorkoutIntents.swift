import AppIntents

// Apple Watch Ultra Action button. Settings › Action Button › Workout › C25K makes a
// press start the next planned run; pressing the Action and side buttons together
// pauses and resumes it.

enum C25KWorkoutStyle: String, AppEnum {
    case nextRun

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "C25K Run"
    static let caseDisplayRepresentations: [C25KWorkoutStyle: DisplayRepresentation] = [
        .nextRun: "Next Run",
    ]
}

struct StartC25KRunIntent: StartWorkoutIntent {
    static let title: LocalizedStringResource = "Start C25K Run"

    @Parameter(title: "Workout")
    var workoutStyle: C25KWorkoutStyle

    static var suggestedWorkouts: [StartC25KRunIntent] { [StartC25KRunIntent(style: .nextRun)] }

    var displayRepresentation: DisplayRepresentation { "Next C25K Run" }

    init() {}

    func perform() async throws -> some IntentResult {
        await MainActor.run { WorkoutManager.shared.startNext() }
        return .result()
    }
}

struct PauseC25KRunIntent: PauseWorkoutIntent {
    static let title: LocalizedStringResource = "Pause C25K Run"

    func perform() async throws -> some IntentResult {
        await MainActor.run { WorkoutManager.shared.pause() }
        return .result()
    }
}

struct ResumeC25KRunIntent: ResumeWorkoutIntent {
    static let title: LocalizedStringResource = "Resume C25K Run"

    func perform() async throws -> some IntentResult {
        await MainActor.run { WorkoutManager.shared.resume() }
        return .result()
    }
}
