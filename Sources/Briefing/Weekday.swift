// Author: JunyoungJung · 2026-12-02
import Foundation

/// Case order is Monday first, the order the settings show. The raw values are the names
/// the old briefing settings (`briefing.json`) use.
public enum Weekday: String, CaseIterable, Comparable, Codable, CodingKeyRepresentable, Sendable {
    case mon, tue, wed, thu, fri, sat, sun

    /// `Calendar.component(.weekday, from:)` numbering: 1 is Sunday, 7 is Saturday.
    init(calendarWeekday: Int) {
        let mondayFirst = (calendarWeekday + 5) % 7
        self = Self.allCases[mondayFirst]
    }

    public static func < (lhs: Weekday, rhs: Weekday) -> Bool {
        allCases.firstIndex(of: lhs)! < allCases.firstIndex(of: rhs)!
    }
}
