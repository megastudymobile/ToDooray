// Author: JunyoungJung · 2026-12-02
import Foundation

public enum ScheduleError: Error, Sendable, Equatable {
    /// A schedule needs at least one work day, or there is no previous work end.
    case noWorkDays
    case endNotAfterStart(start: ClockTime, end: ClockTime)
}

/// One work day's hours. Both ends belong to work time.
public struct DayHours: Hashable, Sendable {
    public let start: ClockTime
    public let end: ClockTime

    public init(start: ClockTime, end: ClockTime) throws(ScheduleError) {
        guard start < end else { throw .endNotAfterStart(start: start, end: end) }
        self.start = start
        self.end = end
    }

    /// For literals already known to be valid.
    fileprivate init(_ start: String, _ end: String) {
        self.start = ClockTime(start)!
        self.end = ClockTime(end)!
    }
}

extension DayHours: Codable {
    private enum CodingKeys: String, CodingKey {
        case start, end
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let start = try container.decode(ClockTime.self, forKey: .start)
        let end = try container.decode(ClockTime.self, forKey: .end)
        guard start < end else {
            throw DecodingError.dataCorruptedError(forKey: .end, in: container, debugDescription: "The end \(end) is not after the start \(start)")
        }
        self.start = start
        self.end = end
    }
}

/// Which days I work and when, possibly different for each weekday. Ported from the old
/// briefing's `settings.py`, which allowed one start and end with per-day overrides.
///
/// Every function takes the time zone the user's wall clock is in.
public struct WorkHours: Hashable, Sendable {
    /// A missing weekday is a day off. Never empty.
    public let days: [Weekday: DayHours]

    public init(days: [Weekday: DayHours]) throws(ScheduleError) {
        guard !days.isEmpty else { throw .noWorkDays }
        self.days = days
    }

    /// Monday to Thursday 09:30–18:30, Friday 09:30–18:00, the old briefing's default.
    public static let standard = WorkHours(checked: [
        .mon: DayHours("09:30", "18:30"),
        .tue: DayHours("09:30", "18:30"),
        .wed: DayHours("09:30", "18:30"),
        .thu: DayHours("09:30", "18:30"),
        .fri: DayHours("09:30", "18:00"),
    ])

    private init(checked days: [Weekday: DayHours]) {
        self.days = days
    }

    /// Work start to work end on `day`, both inclusive. nil on a day off.
    public func window(on day: LocalDay, in timeZone: TimeZone) -> ClosedRange<Date>? {
        guard let hours = days[day.weekday] else { return nil }
        return day.date(at: hours.start, in: timeZone)...day.date(at: hours.end, in: timeZone)
    }

    /// True from the start of a work day through its end, the end itself included.
    public func isWorkTime(_ date: Date, in timeZone: TimeZone) -> Bool {
        let today = LocalDay(containing: date, in: timeZone)
        return window(on: today, in: timeZone)?.contains(date) ?? false
    }

    /// The end of the nearest work day before the day that contains `date`. A full briefing
    /// on Monday reads from Friday's end.
    public func previousWorkEnd(before date: Date, in timeZone: TimeZone) -> Date {
        let today = LocalDay(containing: date, in: timeZone)
        for back in 1...7 {
            if let window = window(on: today.adding(days: -back), in: timeZone) {
                return window.upperBound
            }
        }
        preconditionFailure("WorkHours always holds at least one work day")
    }

    /// Full briefing times on `weekday`: that day's start, then every `hours`, never after
    /// that day's end. Empty on a day off. Each weekday gets its own times, unlike the old
    /// briefing, whose scheduler forced one set of times on every day.
    public func fullRunTimes(on weekday: Weekday, every hours: Int) -> [ClockTime] {
        precondition(hours > 0, "The interval must be positive")
        guard let today = days[weekday] else { return [] }
        let step = hours * 60
        return stride(from: today.start.minutesSinceMidnight, through: today.end.minutesSinceMidnight, by: step)
            .map { ClockTime(hour: $0 / 60, minute: $0 % 60)! }
    }
}

extension WorkHours: Codable {
    /// `{"days": {"mon": {"start": "09:30", "end": "18:30"}, …}}`
    private enum CodingKeys: String, CodingKey {
        case days
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let days = try container.decode([Weekday: DayHours].self, forKey: .days)
        guard !days.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .days, in: container, debugDescription: "At least one work day is needed")
        }
        self.days = days
    }
}
