// Author: JunyoungJung · 2026-12-02
import Foundation

/// How long day files are kept. There is no "forever": the files hold summaries of
/// company messages, which must not pile up without end.
public enum Retention: String, CaseIterable, Codable, Sendable {
    case today, days7, days30, days90, year1

    public static let standard = Retention.days30

    /// How many days back a file survives. `days30` on December 31 keeps December 1 and
    /// deletes November 30. `year1` counts 365 days.
    public var daysBack: Int {
        switch self {
        case .today: 0
        case .days7: 7
        case .days30: 30
        case .days90: 90
        case .year1: 365
        }
    }

    /// The oldest day kept when `today` is today.
    public func oldestKept(today: LocalDay) -> LocalDay {
        today.adding(days: -daysBack)
    }
}
