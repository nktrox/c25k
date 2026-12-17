import Foundation
import WidgetKit

/// What the Home Screen and watch face widgets show. The app writes it to the app group
/// whenever progress changes; the widgets only read it.
struct NextRun: Codable, Equatable, Sendable {
    /// The next plan day, or nil once the program is complete.
    var dayID: String?
    var completed: Int

    var day: PlanDay? { dayID.flatMap(C25KPlan.day) }
    var total: Int { C25KPlan.days.count }

    static let start = NextRun(dayID: C25KPlan.days.first?.id, completed: 0)
    static let widgetKind = "NextRun"

    private static let key = "nextRun"
    /// The app group differs per bundle ID, so it comes from Info.plist.
    private static var defaults: UserDefaults? {
        (Bundle.main.object(forInfoDictionaryKey: "AppGroupID") as? String).flatMap { UserDefaults(suiteName: $0) }
    }

    /// Before the app has run once there's nothing saved, which is the start of the plan.
    static func load() -> NextRun {
        defaults?.data(forKey: key).flatMap { try? JSONDecoder().decode(NextRun.self, from: $0) } ?? start
    }

    /// Saves and refreshes the widgets, if anything changed.
    func publish() {
        guard let defaults = Self.defaults,
              self != defaults.data(forKey: Self.key).flatMap({ try? JSONDecoder().decode(NextRun.self, from: $0) }),
              let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.key)
        WidgetCenter.shared.reloadTimelines(ofKind: Self.widgetKind)
    }
}
