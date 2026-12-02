// Author: JunyoungJung · 2026-12-02
import Foundation

/// A calendar day in the user's time zone, written `YYYY-MM-DD`. One briefing file holds
/// one of these. Day arithmetic ignores time zones, so a daylight saving change never
/// skips or repeats a day.
public struct LocalDay: Hashable, Comparable, Sendable {
    public let year: Int
    public let month: Int
    public let day: Int

    /// nil for a date that does not exist, such as February 30.
    public init?(year: Int, month: Int, day: Int) {
        let components = DateComponents(year: year, month: month, day: day)
        guard (1...9999).contains(year), components.isValidDate(in: Self.utc) else { return nil }
        self.year = year
        self.month = month
        self.day = day
    }

    /// Parses exactly `YYYY-MM-DD` with ASCII digits.
    public init?(_ text: String) {
        guard let match = text.wholeMatch(of: /([0-9]{4})-([0-9]{2})-([0-9]{2})/),
              let year = Int(match.1), let month = Int(match.2), let day = Int(match.3) else { return nil }
        self.init(year: year, month: month, day: day)
    }

    /// The day that contains `date` on a wall clock in `timeZone`.
    public init(containing date: Date, in timeZone: TimeZone) {
        let parts = Self.gregorian(in: timeZone).dateComponents([.year, .month, .day], from: date)
        self.year = parts.year!
        self.month = parts.month!
        self.day = parts.day!
    }

    /// `days` may be negative.
    public func adding(days: Int) -> LocalDay {
        let moved = Self.utc.date(byAdding: .day, value: days, to: noonUTC)!
        return LocalDay(containing: moved, in: .gmt)
    }

    public var weekday: Weekday {
        Weekday(calendarWeekday: Self.utc.component(.weekday, from: noonUTC))
    }

    /// The instant this day shows `time` in `timeZone`. A time skipped by a daylight saving
    /// change moves forward to the next valid instant.
    public func date(at time: ClockTime, in timeZone: TimeZone) -> Date {
        let components = DateComponents(year: year, month: month, day: day, hour: time.hour, minute: time.minute)
        return Self.gregorian(in: timeZone).date(from: components)!
    }

    public static func < (lhs: LocalDay, rhs: LocalDay) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }

    private var noonUTC: Date {
        Self.utc.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    private static let utc = gregorian(in: .gmt)

    /// Always Gregorian, whatever calendar the user picked, so the stored year is the
    /// Gregorian year.
    private static func gregorian(in timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }
}

extension LocalDay: CustomStringConvertible {
    public var description: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }
}

extension LocalDay: Codable {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard let day = LocalDay(text) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not a YYYY-MM-DD day: \(text)")
        }
        self = day
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}
