// Author: JunyoungJung · 2026-12-02
import Briefing
import Foundation

/// 설정 창 브리핑 탭이 저장하는 값. `SettingsStore`가 읽고 쓰고, `AppModel`이 화면에 내놓는다.
///
/// 브리핑 전체를 켜고 끄는 값은 `BriefingSettings`에 없어서 여기에 둔다. 처음 켜기를 마치기 전까지는
/// 꺼져 있다.
struct BriefingPreferences: Equatable, Sendable {
    /// "브리핑 사용". 기본은 꺼짐.
    var enabled = false
    /// 처음 켜기를 한 번 마쳤는지. 마친 뒤로는 켜기 스위치가 바로 켜고, 기존 브리핑 설정 파일도
    /// 다시 읽지 않는다.
    var onboarded = false
    var settings = BriefingSettings()

    static let off = BriefingPreferences()

    /// 브리핑 창이 보여 줄 상태.
    var status: BriefingStatus {
        enabled ? .on(settings) : .off
    }
}

extension BriefingPreferences: Codable {
    private enum CodingKeys: String, CodingKey {
        case enabled, onboarded, settings
    }

    /// 빠진 키는 기본값을 쓴다. 디버그 설정 파일이나 콘솔에서 일부만 적어도 읽힌다.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        onboarded = try container.decodeIfPresent(Bool.self, forKey: .onboarded) ?? false
        settings = try container.decodeIfPresent(BriefingSettings.self, forKey: .settings) ?? BriefingSettings()
    }
}

/// 보관 기간을 바꿀 때 무엇이 지워지는지. 기간을 줄이면 새 기간보다 오래된 날짜 파일을 바로 지운다
/// (정한 것 1).
struct RetentionChange: Equatable {
    let from: Retention
    let to: Retention

    var isShrinking: Bool { to.daysBack < from.daysBack }

    /// `available` 중 새 기간이 남기지 않는 날짜, 오래된 순. 기간을 늘리면 비어 있다.
    func daysToDelete(available: [LocalDay], today: LocalDay) -> [LocalDay] {
        guard isShrinking else { return [] }
        let oldestKept = to.oldestKept(today: today)
        return available.filter { $0 < oldestKept }.sorted()
    }

    /// 확인 창의 제목. 예: `7일보다 오래된 기록이 지워집니다`
    var confirmationTitle: String {
        to == .today ? "오늘 이전의 기록이 모두 지워집니다" : "\(to.daysBack)일보다 오래된 기록이 지워집니다"
    }

    /// 확인 창의 본문. 지울 날짜 수를 알려 준다.
    func confirmationMessage(deletingDays count: Int) -> String {
        count == 0
            ? "지금은 지울 기록이 없습니다. 앞으로 \(BriefingText.retentionName(to)) 동안만 보관합니다."
            : "\(count)일치 기록을 바로 지웁니다. 지운 기록은 되돌릴 수 없습니다."
    }
}

/// 브리핑 탭, 요일별 시간, 처음 켜기가 함께 쓰는 문구와 요약.
enum BriefingText {
    static func weekdayName(_ day: Weekday) -> String {
        switch day {
        case .mon: "월"
        case .tue: "화"
        case .wed: "수"
        case .thu: "목"
        case .fri: "금"
        case .sat: "토"
        case .sun: "일"
        }
    }

    static func runnerName(_ runner: RunnerName) -> String {
        switch runner {
        case .claude: "Claude"
        case .codex: "Codex"
        }
    }

    /// 터미널에서 로그인하는 명령. 앱은 로그인하지 않고 명령만 보여 준다.
    static func loginCommand(_ runner: RunnerName) -> String {
        switch runner {
        case .claude: "claude auth login"
        case .codex: "codex login"
        }
    }

    /// 로그인 상태. 계정 식별자는 `LoginStatus`에 들어오지 않으므로 구독 종류만 보인다.
    /// nil은 아직 확인하는 중이다.
    static func loginStatus(_ status: LoginStatus?) -> String {
        switch status {
        case nil: "확인 중…"
        case .loggedIn(let plan?): "로그인됨 · \(planName(plan))"
        case .loggedIn(nil): "로그인됨"
        case .loggedOut: "로그인 필요"
        case .notInstalled: "설치되지 않음"
        case .unknown: "상태를 확인하지 못함"
        }
    }

    /// `max` → `Max`. `ChatGPT`처럼 대문자가 섞인 이름은 그대로 둔다.
    private static func planName(_ plan: String) -> String {
        plan == plan.lowercased() ? plan.prefix(1).uppercased() + plan.dropFirst() : plan
    }

    static func modelName(_ model: String) -> String {
        model.isEmpty ? "도구 기본값" : model
    }

    static func effortName(_ effort: Effort) -> String {
        effort == .runnerDefault ? "도구 기본값" : effort.rawValue
    }

    static func retentionName(_ retention: Retention) -> String {
        switch retention {
        case .today: "오늘만"
        case .days7: "7일"
        case .days30: "30일"
        case .days90: "90일"
        case .year1: "1년"
        }
    }

    /// 보관 기간 선택지의 이름. 기본값에는 `(기본)`을 붙인다.
    static func retentionChoice(_ retention: Retention) -> String {
        retention == .standard ? "\(retentionName(retention)) (기본)" : retentionName(retention)
    }

    static func time(_ time: ClockTime) -> String { time.description }

    /// 이어지는 요일을 묶는다. 값이 같은 요일이 연달아 있으면 `월~목`처럼 한 이름으로 쓴다.
    /// 쉬는 날(값이 nil)은 건너뛰고, 쉬는 날을 사이에 둔 요일은 묶지 않는다.
    static func groupedDays<Value: Equatable>(_ value: (Weekday) -> Value?) -> [(days: String, value: Value)] {
        var groups: [(first: Weekday, last: Weekday, value: Value)] = []
        var previousWasOff = true
        for day in Weekday.allCases {
            guard let current = value(day) else {
                previousWasOff = true
                continue
            }
            if !previousWasOff, let last = groups.last, last.value == current {
                groups[groups.count - 1].last = day
            } else {
                groups.append((day, day, current))
            }
            previousWasOff = false
        }
        return groups.map { group in
            let name = group.first == group.last
                ? weekdayName(group.first)
                : "\(weekdayName(group.first))~\(weekdayName(group.last))"
            return (name, group.value)
        }
    }

    /// 업무 시간 요약 줄. 예: `["월~목 09:30~18:30", "금 09:30~18:00"]`
    static func hoursLines(_ hours: WorkHours) -> [String] {
        groupedDays { hours.days[$0] }.map { "\($0.days) \(time($0.value.start))~\(time($0.value.end))" }
    }

    /// 전체 브리핑 실행 시각 미리 보기. 예: `[("월~목", "09:30 · 11:30 · …"), ("금", …)]`
    static func runTimeLines(_ hours: WorkHours, every interval: Int) -> [(days: String, times: String)] {
        groupedDays { day -> [ClockTime]? in
            hours.days[day] == nil ? nil : hours.fullRunTimes(on: day, every: interval)
        }
        .map { ($0.days, $0.value.map(time).joined(separator: " · ")) }
    }

    /// 브리핑 탭의 한 줄 미리 보기. 요일마다 시각이 같으면 시각만, 다르면 요일별로 적는다.
    static func runTimeSummary(_ hours: WorkHours, every interval: Int) -> String {
        let lines = runTimeLines(hours, every: interval)
        if lines.count == 1 { return "실행 시각 \(lines[0].times.replacingOccurrences(of: " · ", with: ", "))" }
        return "실행 시각 " + lines.map { "\($0.days) \($0.times.replacingOccurrences(of: " · ", with: ", "))" }.joined(separator: " / ")
    }

    static func intervalName(_ hours: Int) -> String { "\(hours)시간" }

    static func minutesName(_ minutes: Int) -> String { "\(minutes)분" }
}
