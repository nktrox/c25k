import Foundation

/// The rules for starting a run on the watch from the iPhone. The two connect over a
/// mirrored workout session, which can take a while or fail even though the run is going,
/// so the watch also says "began" in an ordinary message.
enum WatchStart {
    enum Outcome: Equatable { case wait, startedNotConnected, noAnswer, notOpened }

    /// What the iPhone makes of the wait so far.
    /// - `elapsed`: seconds since the watch app was asked to open.
    /// - `openFailed`: iOS said it couldn't open the watch app. Not final: it may be open anyway.
    /// - `sinceBegan`: seconds since the watch said the run began, or nil if it hasn't.
    static func outcome(elapsed: Double, openFailed: Bool, sinceBegan: Double?) -> Outcome {
        if let sinceBegan { return sinceBegan < 6 ? .wait : .startedNotConnected }
        if openFailed { return elapsed < 12 ? .wait : .notOpened }
        return elapsed < 30 ? .wait : .noAnswer
    }

    /// What's known about Hello 5K on the paired watch. iOS says whether it's there, but
    /// not whether an install is under way.
    enum WatchApp: Equatable { case noWatch, installed, missing(seconds: Double) }

    /// What the main Start button offers.
    enum Button: Equatable {
        case startOnPhone, startOnWatch
        /// The watch app isn't there yet, and is probably on its way.
        case waiting
        /// It's been missing for a while, so it may need installing by hand.
        case install
    }

    static let installHelpAfter = 120.0

    static func button(runOn: RunDevice, watchApp: WatchApp) -> Button {
        if runOn == .phone { return .startOnPhone }
        switch watchApp {
        // Asked for the watch and there isn't one: starting explains that.
        case .noWatch: return runOn == .watch ? .startOnWatch : .startOnPhone
        case .installed: return .startOnWatch
        case .missing(let seconds): return seconds < installHelpAfter ? .waiting : .install
        }
    }

    /// Seconds the watch waits before trying the iPhone again, after `failures` tries in a row.
    static func retryDelay(failures: Int) -> Double {
        min(60, 2 * pow(2, Double(max(0, failures - 1))))
    }
}
