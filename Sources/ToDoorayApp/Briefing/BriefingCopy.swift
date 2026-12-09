// Author: JunyoungJung · 2026-12-02
import Briefing
import Foundation

/// 패널 브리핑 탭에 보이는 모든 문구. `Copy`처럼 한곳에 모은다.
enum BriefingCopy {
    static let filterAll = "전체"
    static let filterOpenOnly = "미처리만"
    static let previousDay = "이전 날짜"
    static let nextDay = "다음 날짜"
    static let briefNow = "지금 브리핑"

    static let today = "오늘"
    static let yesterday = "어제"
    static let tomorrow = "내일"

    // MARK: 버블

    static func label(_ kind: Briefing.Kind, time: String) -> String {
        switch kind {
        case .realtime: "브리핑 · 실시간 · \(time)"
        // 날짜는 날짜 줄과 날짜 캡슐이 알려 주므로 종류 이름에 '오늘'을 붙이지 않는다.
        case .full: "브리핑 · 전체 · \(time)"
        }
    }

    static func newTodos(_ count: Int) -> String { "새 할 일 \(count)건" }

    // MARK: 만드는 중

    /// 라벨의 시각 자리에 쓴다: `브리핑 · 전체 · 만드는 중`.
    static let making = "만드는 중"
    static func progressTitle(_ kind: Briefing.Kind, requests: Int) -> String {
        switch kind {
        case .realtime: "새 요청 \(requests)건"
        case .full: "오늘 전체 브리핑"
        }
    }
    static func stepCount(_ number: Int, of total: Int) -> String { "\(number)/\(total) 단계" }
    static func stepName(_ step: RunProgress.Step, runner: RunnerName, judgedByJev: Bool) -> String {
        switch step {
        case .messenger: "Dooray 메신저 조회"
        case .tasks: "Dooray 업무 조회"
        case .mail: "메일 조회"
        case .requests: judgedByJev ? "Jev가 요청 판정" : "새 요청 확인"
        case .slack: "\(Copy.runnerName(runner))가 Slack 조회"
        case .analysis: "\(Copy.runnerName(runner))가 분석"
        }
    }
    /// 지금 하는 단계: `Claude가 Slack 조회 중…`
    static func stepNow(_ name: String) -> String { "\(name) 중…" }
    /// 읽은 양. Slack은 도구를 부른 횟수다.
    static func stepMeta(_ step: RunProgress.Step, count: Int) -> String {
        step == .slack ? "\(count)번" : "\(count)건"
    }
    static func fullHeadline(_ dayAndTime: String) -> String { "\(dayAndTime) 기준" }
    static func openChip(_ count: Int) -> String { "미처리 \(count)" }
    static func handledChip(_ count: Int) -> String { "처리 \(count)" }
    static func unavailableChip(_ sources: String) -> String { "확인 못 함 · \(sources)" }
    static func openTodos(_ count: Int) -> String { "미처리 할 일 \(count)건" }
    static func handledItems(_ count: Int) -> String { "처리한 일 \(count)건" }
    static func handledLine(summary: String, evidence: String, place: String) -> String {
        "\(summary). \(evidence) (\(place))"
    }

    static let digests = "대화 요약"
    static let coverage = "확인 범위"
    static func checked(_ source: Source, _ count: Int) -> String { "\(sourceName(source)) \(count)건" }
    static func unavailable(_ source: Source, reason: String) -> String { "확인 못 함: \(sourceName(source)). \(reason)" }
    static func partial(_ range: String) -> String { "일부만 읽음: \(range)" }
    static let nothingChecked = "확인한 항목 없음"

    static func earlierFull(time: String) -> String { "전체 브리핑 · \(time)" }
    /// 이전 전체 브리핑 줄의 요약. 그날 가장 최근 전체 브리핑(`newestTime`)에 없는 할 일·처리한 일 수.
    static func earlierFullSummary(newestTime: String, missingTodos: Int, missingHandled: Int) -> String {
        switch (missingTodos, missingHandled) {
        case (0, 0): "\(newestTime)에 모두 있음"
        case (_, 0): "\(newestTime)에 없는 할 일 \(missingTodos)건"
        case (0, _): "\(newestTime)에 없는 처리 \(missingHandled)건"
        default: "\(newestTime)에 없는 할 일 \(missingTodos) · 처리 \(missingHandled)"
        }
    }
    /// 접는 줄의 손쉬운 사용 값.
    static let expanded = "펼침"
    static let collapsed = "접힘"

    static func quietRun(time: String) -> String { "\(time) · 새 항목 없음" }
    static func workEnded(time: String) -> String { "\(time) · 업무 시간이 끝나 브리핑을 멈췄습니다" }
    static let newFromHere = "여기부터 새 브리핑"

    static func carriedOver(from dayName: String, count: Int) -> String { "브리핑 · \(dayName)에서 넘어온 미처리 \(count)건" }
    static func previousDaySummary(briefings: Int, open: Int) -> String {
        open > 0 ? "브리핑 \(briefings)회 · 미처리 \(open)건 남음" : "브리핑 \(briefings)회 · 미처리 없음"
    }

    // MARK: 카드와 행동

    static let markDone = "처리함"
    static let markNotTodo = "할 일 아님"
    static let undo = "되돌리기"
    static let reportedBefore = "이전에 알림"
    static let new = "신규"
    static let original = "원문"
    static func original(_ number: Int) -> String { "원문 \(number)" }
    /// 누를 수 있는 카드 제목의 도움말.
    static let openOriginal = "원문 열기"
    static func doneState(time: String) -> String { "처리함 · \(time)" }
    static func notTodoLine(_ title: String) -> String { "뺌 · \(title)" }
    static func due(_ when: String) -> String { when.hasSuffix("까지") ? when : "\(when)까지" }
    static func overdue(_ due: String, elapsed: String) -> String { "\(due) · \(elapsed) 지남" }

    static func userAction(_ kind: UserAction.Kind, title: String) -> String {
        switch kind {
        case .done: "처리함 · \(title)"
        case .notTodo: "할 일 아님 · \(title)"
        case .undo: "되돌리기 · \(title)"
        }
    }

    // MARK: 빈 상태와 아래 줄

    static let offTitle = "브리핑이 꺼져 있습니다"
    static let offMessage = "직접 받은 요청, 팀에 내려온 기한, 당일 마감을 Dooray와 Slack에서 모아 알려 줍니다. 읽기만 하고 답장하거나 읽음 처리하지 않습니다."
    static let turnOn = "브리핑 켜기"
    static let offNote = "Claude 또는 Codex CLI 계정이 필요합니다"

    static let waitingTitle = "첫 브리핑을 기다리는 중"
    static func waitingMessage(nextFull: String) -> String {
        "다음 전체 브리핑은 \(nextFull)입니다. 실시간 감시는 지금부터 들어오는 요청만 알리고, 켜기 전의 대화로는 알리지 않습니다."
    }
    static let showSettings = "설정 보기"
    static let briefNowNote = "'지금 브리핑'은 오늘 전체 브리핑을 바로 실행합니다. 몇 분 걸립니다."

    static let restingTitle = "오늘은 브리핑을 쉽니다"
    static func restingMessage(nextStart: String) -> String {
        "업무 시간 밖에는 Dooray와 Slack을 자동으로 조회하지 않습니다. \(nextStart)에 다시 시작합니다."
    }
    static func showDay(_ dayName: String) -> String { "\(dayName) 브리핑 보기" }
    static let changeHours = "업무 시간 바꾸기"
    static let restingNote = "'지금 브리핑'은 업무 시간 밖에도 오늘 전체 브리핑을 바로 실행합니다"

    static let noRecordTitle = "이날은 브리핑 기록이 없습니다"
    static let allClearTitle = "미처리 할 일이 없습니다"
    static let loadFailedTitle = "브리핑 기록을 읽지 못했습니다"

    static func nextFull(_ time: String) -> String { "다음 전체 브리핑 \(time)" }
    static func nextBriefing(_ when: String) -> String { "다음 브리핑 \(when)" }
    static let outsideWorkHours = "업무 시간 밖에는 자동으로 조회하지 않습니다"
    static func watcher(runner: RunnerName, model: String, enabled: Bool) -> String {
        let name = runner == .claude ? "Claude" : "Codex"
        let parts = [name, model.isEmpty ? nil : model, enabled ? "실시간 감시 켜짐" : "실시간 감시 꺼짐"]
        return parts.compactMap { $0 }.joined(separator: " · ")
    }

    // MARK: 이름

    static func sourceName(_ source: Source) -> String {
        switch source {
        case .task: "업무"
        case .chat: "메신저"
        case .mail: "메일"
        case .slack: "Slack"
        }
    }

    /// 대화 요약 개수를 출처별 단위로 쓴다: 방, 프로젝트, 메일, 채널.
    static func digestCount(_ source: Source, _ count: Int) -> String {
        switch source {
        case .chat: "방 \(count)"
        case .task: "프로젝트 \(count)"
        case .mail: "메일 \(count)"
        case .slack: "채널 \(count)"
        }
    }
}

/// 브리핑 탭의 날짜·시각 문자열. `Format`처럼 달력 구성 요소로 만든다.
enum BriefingFormat {
    private static let weekdays = ["일", "월", "화", "수", "목", "금", "토"]

    /// `12/2(수)`
    static func shortDay(_ day: LocalDay) -> String {
        "\(day.month)/\(day.day)(\(weekdays[day.weekday.sundayFirstIndex]))"
    }

    /// `12월 2일 수요일`
    static func longDay(_ day: LocalDay) -> String {
        "\(day.month)월 \(day.day)일 \(weekdays[day.weekday.sundayFirstIndex])요일"
    }

    /// `월요일`
    static func weekdayName(_ day: LocalDay) -> String {
        "\(weekdays[day.weekday.sundayFirstIndex])요일"
    }

    /// `day`가 `today`와 그만큼 가까우면 `오늘`, `어제`, `내일`, 아니면 `12/2(수)`.
    static func relativeDay(_ day: LocalDay, today: LocalDay) -> String {
        switch day {
        case today: BriefingCopy.today
        case today.adding(days: -1): BriefingCopy.yesterday
        case today.adding(days: 1): BriefingCopy.tomorrow
        default: shortDay(day)
        }
    }

    /// `오늘 · 12월 2일 수요일`, `어제 · …`, 그 밖에는 긴 날짜만.
    static func dayHeader(_ day: LocalDay, today: LocalDay) -> String {
        switch day {
        case today: "\(BriefingCopy.today) · \(longDay(day))"
        case today.adding(days: -1): "\(BriefingCopy.yesterday) · \(longDay(day))"
        default: longDay(day)
        }
    }

    /// `14:02`
    static func time(_ date: Date, in timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    /// `day`와 같은 날이면 `14:02`, 다른 날이면 `12/1(화) 14:02`.
    static func time(_ date: Date, on day: LocalDay, in timeZone: TimeZone) -> String {
        let dateDay = LocalDay(containing: date, in: timeZone)
        let clock = time(date, in: timeZone)
        return dateDay == day ? clock : "\(shortDay(dateDay)) \(clock)"
    }

    /// `5분`, `3시간`, `2일`. 1분보다 짧게 쓰지 않는다.
    static func elapsed(_ seconds: TimeInterval) -> String {
        let minutes = max(Int(seconds) / 60, 1)
        if minutes < 60 { return "\(minutes)분" }
        if minutes < 24 * 60 { return "\(minutes / 60)시간" }
        return "\(minutes / (24 * 60))일"
    }
}

private extension Weekday {
    /// 일요일부터 시작하는 목록의 위치.
    var sundayFirstIndex: Int {
        switch self {
        case .sun: 0
        case .mon: 1
        case .tue: 2
        case .wed: 3
        case .thu: 4
        case .fri: 5
        case .sat: 6
        }
    }
}
