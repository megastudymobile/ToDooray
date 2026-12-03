// Author: JunyoungJung · 2026-12-02
import Briefing
import Foundation

/// 요일별 시간 시트가 고치는 값. 칸은 글자 그대로 두고, 저장할 때 `WorkHours`로 바꾸며 검사한다.
/// 검사 규칙은 P2의 `WorkHours`·`DayHours`와 같다: 퇴근은 출근보다 늦고, 근무일은 하나 이상.
struct HoursDraft: Equatable {
    struct Day: Equatable {
        var isWorkDay: Bool
        var start: String
        var end: String
    }

    enum Problem: Error, Equatable {
        case noWorkDays
        /// `HH:MM`이 아닌 칸이 있다.
        case notATime(Weekday)
        case endNotAfterStart(Weekday)

        var message: String {
            switch self {
            case .noWorkDays: "근무일을 하루 이상 골라 주세요"
            case .notATime(let day): "\(BriefingText.weekdayName(day))요일 시각을 09:30처럼 적어 주세요"
            case .endNotAfterStart(let day): "\(BriefingText.weekdayName(day))요일 퇴근은 출근보다 늦어야 합니다"
            }
        }
    }

    /// 쉬는 날을 근무일로 바꿀 때 처음 채우는 시각.
    static let defaultStart = "09:30"
    static let defaultEnd = "18:30"

    /// 일곱 요일 모두 있다.
    private(set) var days: [Weekday: Day]

    /// 쉬는 날의 칸은 기본 시각으로 채워 두고 잠근다.
    init(_ hours: WorkHours) {
        days = Dictionary(uniqueKeysWithValues: Weekday.allCases.map { weekday in
            if let today = hours.days[weekday] {
                (weekday, Day(isWorkDay: true, start: today.start.description, end: today.end.description))
            } else {
                (weekday, Day(isWorkDay: false, start: Self.defaultStart, end: Self.defaultEnd))
            }
        })
    }

    subscript(day: Weekday) -> Day {
        get { days[day]! }
        set { days[day] = newValue }
    }

    /// 근무일 하나의 문제. 쉬는 날은 칸을 보지 않는다.
    func problem(on weekday: Weekday) -> Problem? {
        let day = self[weekday]
        guard day.isWorkDay else { return nil }
        guard let start = ClockTime(day.start.trimmed), let end = ClockTime(day.end.trimmed) else {
            return .notATime(weekday)
        }
        return start < end ? nil : .endNotAfterStart(weekday)
    }

    /// 시각 칸 하나. 시트가 문제 있는 칸을 빨간 테두리로 가리킬 때 쓴다.
    enum Field: Hashable {
        case start
        case end
    }

    /// 근무일 하나에서 고쳐야 할 칸. 시각이 아닌 칸은 그 칸만, 퇴근이 이르면 퇴근 칸을 가리킨다.
    func fieldsToFix(on weekday: Weekday) -> Set<Field> {
        let day = self[weekday]
        switch problem(on: weekday) {
        case .notATime:
            var fields: Set<Field> = []
            if ClockTime(day.start.trimmed) == nil { fields.insert(.start) }
            if ClockTime(day.end.trimmed) == nil { fields.insert(.end) }
            return fields
        case .endNotAfterStart:
            return [.end]
        case .noWorkDays, nil:
            return []
        }
    }

    /// 저장할 수 있으면 업무 시간, 아니면 월요일부터 본 첫 문제.
    func validated() -> Result<WorkHours, Problem> {
        var result: [Weekday: DayHours] = [:]
        for weekday in Weekday.allCases {
            if let problem = problem(on: weekday) { return .failure(problem) }
            let day = self[weekday]
            guard day.isWorkDay, let start = ClockTime(day.start.trimmed), let end = ClockTime(day.end.trimmed) else { continue }
            do {
                result[weekday] = try DayHours(start: start, end: end)
            } catch {
                return .failure(.endNotAfterStart(weekday))
            }
        }
        do {
            return .success(try WorkHours(days: result))
        } catch {
            return .failure(.noWorkDays)
        }
    }

    /// 다른 근무일 대부분과 시각이 다른 근무일. 시트에 "다른 요일과 다름"을 붙인다.
    func differsFromOthers(_ weekday: Weekday) -> Bool {
        let workDays = Weekday.allCases.filter { self[$0].isWorkDay }
        guard self[weekday].isWorkDay, workDays.count > 2 else { return false }
        let pairs = workDays.map { "\(self[$0].start)-\(self[$0].end)" }
        let counts = Dictionary(pairs.map { ($0, 1) }, uniquingKeysWith: +)
        // 같은 수면 월요일에 가까운 쪽. max(by:)는 같은 값 중 처음 것을 돌려준다.
        guard let common = pairs.max(by: { counts[$0]! < counts[$1]! }), counts[common]! > 1 else { return false }
        return "\(self[weekday].start)-\(self[weekday].end)" != common
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespaces) }
}
