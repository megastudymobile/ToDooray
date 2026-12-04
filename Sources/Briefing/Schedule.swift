// Author: JunyoungJung · 2026-12-02
import Foundation

public enum ScheduleError: Error, Sendable, Equatable {
    /// 근무일이 하루는 있어야 한다. 없으면 이전 업무 종료 시각이 없다.
    case noWorkDays
    case endNotAfterStart(start: ClockTime, end: ClockTime)
}

/// 근무일 하루의 업무 시간. 양 끝 시각도 업무 시간에 든다.
public struct DayHours: Hashable, Sendable {
    public let start: ClockTime
    public let end: ClockTime

    public init(start: ClockTime, end: ClockTime) throws(ScheduleError) {
        guard start < end else { throw .endNotAfterStart(start: start, end: end) }
        self.start = start
        self.end = end
    }

    /// 이미 올바르다고 아는 리터럴에 쓴다.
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

/// 내가 일하는 요일과 시간. 요일마다 다를 수 있다. 기존 브리핑의 `settings.py`에서 옮겼고,
/// 그쪽은 시작·종료 시각 하나에 요일별 예외를 둘 수 있었다.
///
/// 모든 함수는 사용자의 벽시계가 따르는 시간대를 받는다.
public struct WorkHours: Hashable, Sendable {
    /// 없는 요일은 쉬는 날이다. 비어 있는 일은 없다.
    public let days: [Weekday: DayHours]

    public init(days: [Weekday: DayHours]) throws(ScheduleError) {
        guard !days.isEmpty else { throw .noWorkDays }
        self.days = days
    }

    /// 월요일부터 목요일은 09:30–18:30, 금요일은 09:30–18:00. 기존 브리핑의 기본값이다.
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

    /// `day`의 업무 시작부터 종료까지, 양 끝 포함. 쉬는 날이면 nil.
    public func window(on day: LocalDay, in timeZone: TimeZone) -> ClosedRange<Date>? {
        guard let hours = days[day.weekday] else { return nil }
        return day.date(at: hours.start, in: timeZone)...day.date(at: hours.end, in: timeZone)
    }

    /// 근무일의 시작부터 종료까지 true. 종료 시각 자체도 포함한다.
    public func isWorkTime(_ date: Date, in timeZone: TimeZone) -> Bool {
        let today = LocalDay(containing: date, in: timeZone)
        return window(on: today, in: timeZone)?.contains(date) ?? false
    }

    /// `date`가 속한 날짜 전의 가장 가까운 근무일의 종료 시각. 월요일 전체 브리핑은 금요일
    /// 종료 시각부터 읽는다.
    public func previousWorkEnd(before date: Date, in timeZone: TimeZone) -> Date {
        let today = LocalDay(containing: date, in: timeZone)
        for back in 1...7 {
            if let window = window(on: today.adding(days: -back), in: timeZone) {
                return window.upperBound
            }
        }
        preconditionFailure("WorkHours always holds at least one work day")
    }

    /// `weekday`의 전체 브리핑 시각. 그날의 시작 시각부터 `hours`마다 잡고 그날의 종료 시각을
    /// 넘기지 않는다. 쉬는 날이면 비어 있다. 요일마다 시각을 따로 정한다. 기존 브리핑의
    /// 스케줄러는 모든 요일에 같은 시각을 강제했다.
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
