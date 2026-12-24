import Foundation

/// Sees a spoken cue through: if it can't start, or something cuts it off (a notification,
/// Siri, a call), it's tried again until it has played in full or is too old to be useful.
/// Used on both watch and phone; the owner says how to play through its audio session.
@MainActor
final class CueDelivery {
    struct Output {
        /// Gets the audio session ready. `attempt` counts from 1 for each cue.
        var activate: (_ attempt: Int) async throws -> Void
        /// Starts playing; false if it couldn't.
        var play: (String) -> Bool
        var isPlaying: () -> Bool
        /// Whether what was last played got to its end.
        var completed: () -> Bool
        var stop: () -> Void
        /// Called once per cue, just after it starts. True if it moved to another audio
        /// route and has to start again.
        var rerouted: () async -> Bool = { false }
        /// Called after giving up, to let go of the audio session.
        var release: () -> Void
    }

    /// How long a cue is worth repeating: when to run or walk matters for longer than
    /// "Ten seconds".
    static func window(basic: Bool) -> TimeInterval { basic ? 10 : 3 }

    private let output: Output
    private let now: () -> Date
    private let sleep: (TimeInterval) async -> Void
    private var task: Task<Void, Never>?
    private var current = 0
    /// A cue is playing or waiting to be tried again.
    private(set) var isBusy = false

    init(output: Output, now: @escaping () -> Date = { .now },
         sleep: @escaping (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) }) {
        self.output = output
        self.now = now
        self.sleep = sleep
    }

    /// Says `text`, replacing any cue still going: the latest is the one that matters.
    /// - `startWithin`: give up sooner if it hasn't started by then.
    /// - `onStart`: called once, when it is known to be playing.
    func say(_ text: String, window: TimeInterval, startWithin: TimeInterval? = nil, onStart: (() -> Void)? = nil) {
        stop()
        isBusy = true
        let id = current
        task = Task { [weak self] in
            await self?.deliver(text, window: window, startWithin: startWithin ?? window, onStart: onStart)
            if let self, self.current == id { self.isBusy = false }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        current += 1
        isBusy = false
        output.stop()
    }

    private func deliver(_ text: String, window: TimeInterval, startWithin: TimeInterval, onStart: (() -> Void)?) async {
        let began = now()
        var attempt = 0, started = false, checkedRoute = false
        while !Task.isCancelled {
            attempt += 1
            do { try await output.activate(attempt) } catch {
                // Try to play regardless: the player also asks for the session itself.
                CueLog.add("Audio refused (\((error as NSError).code)): \(text)")
            }
            if Task.isCancelled { return }
            if output.play(text) {
                await sleep(0.3)
                if Task.isCancelled { return }
                if !started, output.isPlaying() || output.completed() {
                    started = true
                    onStart?()
                }
                if !checkedRoute, output.isPlaying() {
                    checkedRoute = true
                    if await output.rerouted() { attempt = 0; continue }
                }
                while output.isPlaying() {
                    await sleep(0.2)
                    if Task.isCancelled { return }
                }
                // "Finished" can arrive a moment after playing stops.
                if !output.completed() { await sleep(0.2) }
                if Task.isCancelled { return }
                if output.completed() {
                    CueLog.add("Played\(attempt > 1 ? " on try \(attempt)" : ""): \(text)")
                    return
                }
                CueLog.add("Cut off: \(text)")
            } else {
                CueLog.add("Couldn't play: \(text)")
            }
            if now().timeIntervalSince(began) + 0.5 > (started ? window : min(window, startWithin)) {
                CueLog.add("Gave up: \(text)")
                output.release()
                return
            }
            await sleep(0.5)
        }
    }
}
