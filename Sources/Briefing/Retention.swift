// Author: JunyoungJung · 2026-12-02
import Foundation

/// 날짜 파일을 보관하는 기간. "영구 보관"은 없다. 파일에 회사 메시지의 요약이 들어 있어
/// 끝없이 쌓이면 안 된다.
public enum Retention: String, CaseIterable, Codable, Sendable {
    case today, days7, days30, days90, year1

    public static let standard = Retention.days30

    /// 파일이 며칠 전까지 남는지. `days30`이면 12월 31일에 12월 1일 파일은 남기고 11월 30일
    /// 파일은 지운다. `year1`은 365일로 센다.
    public var daysBack: Int {
        switch self {
        case .today: 0
        case .days7: 7
        case .days30: 30
        case .days90: 90
        case .year1: 365
        }
    }

    /// `today`가 오늘일 때 남기는 가장 오래된 날짜.
    public func oldestKept(today: LocalDay) -> LocalDay {
        today.adding(days: -daysBack)
    }
}
