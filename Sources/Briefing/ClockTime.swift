// Author: JunyoungJung · 2026-12-02
import Foundation

/// 분 단위의 벽시계 시각. 24시간제 `HH:MM`으로 적는다.
public struct ClockTime: Hashable, Comparable, Sendable {
    public let hour: Int
    public let minute: Int

    /// 00:00...23:59 밖이면 nil.
    public init?(hour: Int, minute: Int) {
        guard (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        self.hour = hour
        self.minute = minute
    }

    /// 정확히 `HH:MM`만 읽는다. 양쪽 모두 ASCII 숫자 두 자리여서 `09:30`은 되고 `9:30`이나 `24:00`은 안 된다.
    public init?(_ text: String) {
        guard let match = text.wholeMatch(of: /([0-9]{2}):([0-9]{2})/),
              let hour = Int(match.1), let minute = Int(match.2) else { return nil }
        self.init(hour: hour, minute: minute)
    }

    /// 자정부터 지난 분.
    public var minutesSinceMidnight: Int { hour * 60 + minute }

    public static func < (lhs: ClockTime, rhs: ClockTime) -> Bool {
        lhs.minutesSinceMidnight < rhs.minutesSinceMidnight
    }
}

extension ClockTime: CustomStringConvertible {
    public var description: String {
        String(format: "%02d:%02d", hour, minute)
    }
}

extension ClockTime: Codable {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard let time = ClockTime(text) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not an HH:MM time: \(text)")
        }
        self = time
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}
