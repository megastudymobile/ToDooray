// Author: JunyoungJung · 2026-12-02
import Foundation

/// case 순서는 설정 화면처럼 월요일부터다. raw value는 기존 브리핑 설정(`briefing.json`)이
/// 쓰는 이름이다.
public enum Weekday: String, CaseIterable, Comparable, Codable, CodingKeyRepresentable, Sendable {
    case mon, tue, wed, thu, fri, sat, sun

    /// `Calendar.component(.weekday, from:)`의 번호. 1이 일요일, 7이 토요일이다.
    init(calendarWeekday: Int) {
        let mondayFirst = (calendarWeekday + 5) % 7
        self = Self.allCases[mondayFirst]
    }

    public static func < (lhs: Weekday, rhs: Weekday) -> Bool {
        allCases.firstIndex(of: lhs)! < allCases.firstIndex(of: rhs)!
    }
}
