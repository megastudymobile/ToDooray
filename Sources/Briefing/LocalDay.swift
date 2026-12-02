// Author: JunyoungJung · 2026-12-02
import Foundation

/// 사용자 시간대의 달력 날짜. `YYYY-MM-DD`로 적는다. 브리핑 파일 하나가 날짜 하나를 맡는다.
/// 날짜 계산은 시간대를 보지 않으므로, 일광 절약 시간이 바뀌어도 날짜를 건너뛰거나
/// 되풀이하지 않는다.
public struct LocalDay: Hashable, Comparable, Sendable {
    public let year: Int
    public let month: Int
    public let day: Int

    /// 2월 30일처럼 없는 날짜면 nil.
    public init?(year: Int, month: Int, day: Int) {
        let components = DateComponents(year: year, month: month, day: day)
        guard (1...9999).contains(year), components.isValidDate(in: Self.utc) else { return nil }
        self.year = year
        self.month = month
        self.day = day
    }

    /// ASCII 숫자로 된 정확한 `YYYY-MM-DD`만 읽는다.
    public init?(_ text: String) {
        guard let match = text.wholeMatch(of: /([0-9]{4})-([0-9]{2})-([0-9]{2})/),
              let year = Int(match.1), let month = Int(match.2), let day = Int(match.3) else { return nil }
        self.init(year: year, month: month, day: day)
    }

    /// `timeZone`의 벽시계로 `date`가 속한 날짜.
    public init(containing date: Date, in timeZone: TimeZone) {
        let parts = Self.gregorian(in: timeZone).dateComponents([.year, .month, .day], from: date)
        self.year = parts.year!
        self.month = parts.month!
        self.day = parts.day!
    }

    /// `days`는 음수여도 된다.
    public func adding(days: Int) -> LocalDay {
        let moved = Self.utc.date(byAdding: .day, value: days, to: noonUTC)!
        return LocalDay(containing: moved, in: .gmt)
    }

    public var weekday: Weekday {
        Weekday(calendarWeekday: Self.utc.component(.weekday, from: noonUTC))
    }

    /// 이 날짜에 `timeZone`의 시계가 `time`을 가리키는 순간. 일광 절약 시간 전환으로 건너뛴
    /// 시각이면 그다음 유효한 순간으로 옮긴다.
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

    /// 사용자가 고른 달력과 상관없이 언제나 그레고리력을 써서, 저장한 연도가 그레고리력 연도가
    /// 되게 한다.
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
