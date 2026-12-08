import Briefing
import DooraySync
import Foundation

// Everything the user reads is computed here from (AppState, now, calendar). Views and the
// status item only lay these values out, and the debug console prints the same values.

// MARK: - Menu bar

enum StatusSymbol: String, Equatable {
    case normal
    case allDone
    case attention
}

struct StatusTitle: Equatable {
    var symbol: StatusSymbol
    /// Preferred text, already capped. Empty means the icon alone.
    var full: String
    /// Shown when `full` gets the status item hidden: the open count, or empty.
    var compact: String
    /// 업무 제목 뒤에 붙는 브리핑 표시. 읽지 않은 브리핑이나 문제가 있을 때만 있다.
    var badge: TitleBadge? = nil

    /// 사다리 단계마다 메뉴바에 보이는 글. 브리핑 표시는 `full`에서만 길게 쓰고, 좁은 단계에서는
    /// 점이나 느낌표 하나로 남긴다. 아이콘만 보이는 단계에서도 표시는 남는다.
    func text(for form: TitleLadder.Form) -> String {
        let base = switch form {
        case .full, .dot: full
        case .compact: compact
        case .iconOnly: ""
        }
        let mark = form == .full ? badge?.full : badge?.short
        return [base, mark ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// 브리핑 표시를 줄이는 `dot` 단계가 의미 있는지. 줄여도 같은 글이면 건너뛴다.
    var hasDotForm: Bool {
        text(for: .full) != text(for: .dot)
    }

    func badged(_ badge: TitleBadge?) -> StatusTitle {
        var title = self
        title.badge = badge
        return title
    }

    /// With a list, the title follows the next deadline today. An overdue task is not the
    /// title: the oldest one sorts first and would stay pinned to the menu bar for weeks.
    /// A stale list renders like a fresh one, since it is still the best answer available.
    /// 직접 숨긴 업무는 세지 않고, 오래 밀린 업무(`TaskDisplay.isStale`)는 "마감 지남" 숫자에서 뺀다.
    /// 그래야 메뉴바 숫자가 최근에 놓친 업무만 가리킨다.
    static func make(state: AppState, filter: TaskFilter, display: TaskDisplay, now: Date, calendar: Calendar) -> StatusTitle {
        guard let snapshot = state.snapshot else {
            switch state {
            case .needsSetup: return StatusTitle(symbol: .attention, full: Copy.titleNeedsSetup, compact: "")
            case .authFailed: return StatusTitle(symbol: .attention, full: Copy.titleAuthFailed, compact: "")
            case .failed: return StatusTitle(symbol: .attention, full: "", compact: "")
            case .loading, .loaded, .stale: return StatusTitle(symbol: .normal, full: "", compact: "")
            }
        }

        let shown = display.apply(filter.apply(snapshot.tasks).visible, now: now).visible
        let items = Agenda.items(shown, now: now, calendar: calendar)
        guard !items.isEmpty else {
            return StatusTitle(symbol: .allDone, full: Copy.titleNothingOpen, compact: "")
        }
        let count = String(items.count)
        if let next = items.first(where: { $0.urgency == .dueToday }) {
            return StatusTitle(symbol: .normal, full: TitleText.capped(next.task.subject), compact: count)
        }
        let overdue = items.count { $0.urgency == .overdue && !display.isStale($0, now: now, calendar: calendar) }
        let full = overdue > 0 ? Copy.titleOverdue(overdue) : Copy.titleOpen(items.count)
        return StatusTitle(symbol: .normal, full: full, compact: count)
    }
}

/// 메뉴바 제목에 붙는 브리핑 표시. 와이어프레임 7번: 메뉴바 제목은 읽지 않은 할 일이 있을 때와
/// 문제가 있을 때만 바뀌고, 감지와 확인 중에는 패널 줄만 바뀐다.
enum TitleBadge: Equatable {
    /// `• 새 요청 2`. 좁으면 `•`.
    case unread(count: Int)
    /// `!`. 연속 실패가 끝날 때까지 남는다.
    case problem

    static func make(_ state: BriefingState) -> TitleBadge? {
        switch state {
        case .unread(let unread): .unread(count: unread.count)
        case .problem: .problem
        case .off, .outsideHours, .idle, .detected, .running: nil
        }
    }

    var full: String {
        switch self {
        case .unread(let count): "\(Copy.badgeDot) \(Copy.badgeUnread(count))"
        case .problem: Copy.badgeProblem
        }
    }

    var short: String {
        switch self {
        case .unread: Copy.badgeDot
        case .problem: Copy.badgeProblem
        }
    }
}

enum TitleText {
    /// Hangul, CJK and fullwidth characters count 2 and everything else 1. Twenty-six units is
    /// about thirteen Hangul syllables, the width the subject and its due time used to share,
    /// so the item stays under roughly 190 pt on a crowded menu bar.
    static let maxUnits = 26

    static func capped(_ text: String, maxUnits: Int = maxUnits) -> String {
        let collapsed = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard collapsed.reduce(0, { $0 + units(of: $1) }) > maxUnits else { return collapsed }

        var kept = ""
        var used = 1
        for character in collapsed {
            let width = units(of: character)
            if used + width > maxUnits { break }
            kept.append(character)
            used += width
        }
        return kept.trimmingCharacters(in: .whitespaces) + "…"
    }

    private static func units(of character: Character) -> Int {
        guard let scalar = character.unicodeScalars.first else { return 0 }
        if scalar.properties.isEmojiPresentation { return 2 }
        switch scalar.value {
        case 0x1100...0x115F, 0x2E80...0xA4CF, 0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFE30...0xFE4F,
             0xFF00...0xFF60, 0xFFE0...0xFFE6, 0x1F300...0x1FAFF:
            return 2
        default:
            return 1
        }
    }
}

// MARK: - Panel

struct PanelModel: Equatable {
    struct Header: Equatable, Encodable {
        var weekday: String
        var date: String
        /// The tasks the filter shows. nil when there is no list to count.
        var openCount: Int?
        /// 읽지 않은 브리핑의 할 일 수. 0이어도 보이고, 브리핑이 꺼져 있으면 nil이라 숨긴다.
        var unreadBriefings: Int?

        /// 브리핑이 켜져 있으면 두 숫자가 업무·브리핑 탭이다.
        var isTabs: Bool { unreadBriefings != nil }

        /// 남은 업무 자리의 글자. 탭이면 목록을 받기 전에도 자리를 지키도록 '–'를 쓰고, 탭이 아니면 숨긴다.
        var openCountText: String? {
            if let openCount { return "\(openCount)" }
            return isTabs ? Copy.openCountUnknown : nil
        }
    }

    struct Row: Equatable, Identifiable {
        var task: DoorayTask
        var urgency: Urgency
        var subject: String
        var detail: String
        var id: String { task.id }
    }

    /// 마감이 오래 지난 업무를 접어 두는 묶음. 패널에서 누르면 펼친다.
    struct StaleGroup: Equatable {
        var title: String
        var rows: [Row]
    }

    /// The earliest upcoming task and how many more upcoming tasks follow it.
    struct Next: Equatable {
        var task: DoorayTask
        var subject: String
        var when: String
        var moreCount: Int
    }

    enum Body: Equatable {
        case needsSetup
        case loading
        case authFailed
        case failed(message: String)
        case allDone
        /// `today` holds overdue, due-today and no-due tasks in the order `TaskDisplay.sort` picks, contract
        /// order by default. Upcoming tasks fold into `next`. 오래 밀린 마감 지남 업무는 `today` 대신 `stale`에
        /// 같은 순서로 둔다.
        case tasks(today: [Row], stale: StaleGroup?, next: Next?)
    }

    var header: Header
    var body: Body
    var footer: String?
    /// Tasks the filter hides. nil when no filter is on or there is no list.
    var hiddenCount: Int?
    /// 사용자가 패널에서 직접 숨긴 업무 가운데 필터를 통과한 수. 목록이 없으면 0이다.
    var userHiddenCount = 0

    /// The panel never hides work silently: with a filter on, this line says how much it hides.
    var filterNote: String? { hiddenCount.map(Copy.filterNote) }
    /// 직접 숨긴 업무가 있을 때만 있는 줄. 누르면 설정 창의 숨긴 목록을 연다.
    var userHiddenNote: String? { userHiddenCount > 0 ? Copy.userHiddenNote(userHiddenCount) : nil }

    static func make(
        state: AppState,
        filter: TaskFilter,
        display: TaskDisplay,
        unreadBriefings: Int?,
        now: Date,
        calendar: Calendar
    ) -> PanelModel {
        let filtered = state.snapshot.map { filter.apply($0.tasks) }
        let shown = filtered.map { display.apply($0.visible, now: now) }
        let header = Header(
            weekday: Format.weekday(now, calendar),
            date: Format.longDate(now, calendar),
            openCount: shown?.visible.count,
            unreadBriefings: unreadBriefings
        )
        guard let snapshot = state.snapshot, let filtered, let shown else {
            let body: Body = switch state {
            case .needsSetup: .needsSetup
            case .authFailed: .authFailed
            case .failed(let error): .failed(message: Copy.failure(error))
            case .loading, .loaded, .stale: .loading
            }
            return PanelModel(header: header, body: body, footer: nil, hiddenCount: nil)
        }
        let hiddenCount = filter.isActive ? filtered.hiddenCount : nil
        let userHiddenCount = shown.hiddenCount

        let footer: String = if case .stale(_, let error) = state {
            Copy.staleFooter(reason: Copy.failure(error), fetchedAt: Format.time(snapshot.fetchedAt, calendar))
        } else {
            Copy.updated(Format.ago(snapshot.fetchedAt, now: now))
        }

        let items = Agenda.items(shown.visible, now: now, calendar: calendar)
        guard !items.isEmpty else {
            return PanelModel(header: header, body: .allDone, footer: footer, hiddenCount: hiddenCount, userHiddenCount: userHiddenCount)
        }
        // Work already in progress belongs to today even when its deadline is later.
        let belongsToday = { (item: AgendaItem) in item.urgency != .upcoming || item.task.state == .working }
        let isStale = { (item: AgendaItem) in display.isStale(item, now: now, calendar: calendar) }
        let row = { (item: AgendaItem) in
            Row(
                task: item.task,
                urgency: item.urgency,
                subject: item.task.subject,
                detail: Format.detail(item, now: now, calendar: calendar)
            )
        }
        let upcoming = items.filter { !belongsToday($0) }
        let today = display.sort.ordered(items.filter { belongsToday($0) && !isStale($0) }).map(row)
        let staleRows = display.sort.ordered(items.filter(isStale)).map(row)
        let stale = staleRows.isEmpty ? nil : StaleGroup(
            title: Copy.staleGroup(count: staleRows.count, days: display.staleAfterDays ?? 0),
            rows: staleRows
        )
        let next = upcoming.first.flatMap { first in
            first.task.dueDate.map { due in
                Next(
                    task: first.task,
                    subject: first.task.subject,
                    when: Format.when(due, now: now, calendar: calendar),
                    moreCount: upcoming.count - 1
                )
            }
        }
        return PanelModel(
            header: header,
            body: .tasks(today: today, stale: stale, next: next),
            footer: footer,
            hiddenCount: hiddenCount,
            userHiddenCount: userHiddenCount
        )
    }
}

// MARK: - Panel briefing row

/// 패널의 브리핑 줄. 와이어프레임 7번의 오른쪽 칸을 상태마다 하나씩 만든다.
struct BriefingRow: Equatable {
    enum Style: String, Equatable {
        /// 테두리 없음. 평소, 감지, 확인 중, 업무 시간 밖.
        case plain
        /// 강조색 점선 테두리. 읽지 않은 브리핑.
        case unread
        /// 점선 테두리. 브리핑이 멈춘 문제.
        case problem
        /// 켜기 안내. 닫기 버튼이 있다.
        case promo
    }

    struct Button: Equatable {
        var title: String
        var action: PanelAction
        /// 감시기(P7)가 들어오기 전의 "지금 확인"처럼 아직 할 수 없는 동작은 꺼 둔다.
        var isEnabled: Bool
    }

    var style: Style
    var title: String
    var detail: String?
    /// 확인하는 중에 진행 막대를 그린다.
    var showsProgress = false
    var button: Button?
    /// 줄을 누르면 하는 일.
    var action: PanelAction
    /// 경과 시간을 보여 주므로 매초 다시 만든다.
    var ticksEverySecond = false

    /// `promoDismissed`는 사용자가 꺼짐 상태의 켜기 안내를 닫았는지. 닫았으면 줄이 없다.
    static func make(_ state: BriefingState, promoDismissed: Bool, now: Date, calendar: Calendar) -> BriefingRow? {
        switch state {
        case .off:
            guard !promoDismissed else { return nil }
            return BriefingRow(style: .promo, title: Copy.briefingTurnOn, detail: Copy.briefingPromo, action: .openSettings)

        case .outsideHours(let nextStart):
            return BriefingRow(
                style: .plain,
                title: Copy.briefingOutsideHours,
                detail: nextStart.map { Copy.briefingRestarts(Format.when($0, now: now, calendar: calendar)) },
                action: .openBriefing
            )

        case .idle(let lastChecked, let nextFull):
            let parts = [
                lastChecked.map { Copy.briefingChecked(Format.time($0, calendar)) },
                nextFull.flatMap { $0 > now ? Copy.briefingNextFull(Format.time($0, calendar)) : nil },
            ].compactMap { $0 }
            return BriefingRow(
                style: .plain,
                title: Copy.briefingIdle,
                detail: parts.isEmpty ? nil : parts.joined(separator: " · "),
                action: .openBriefing
            )

        case .detected(let count, let runAt):
            return BriefingRow(
                style: .plain,
                title: Copy.briefingDetected(count),
                detail: Copy.briefingRunsIn(minutes: Int((runAt.timeIntervalSince(now) / 60).rounded(.up))),
                button: Button(title: Copy.briefingCheckNow, action: .briefNow, isEnabled: true),
                action: .openBriefing
            )

        case .running(let count, let startedAt):
            return BriefingRow(
                style: .plain,
                title: Copy.briefingRunning,
                detail: Copy.briefingElapsed(count: count, elapsed: Format.stopwatch(now.timeIntervalSince(startedAt))),
                showsProgress: true,
                action: .openBriefing,
                ticksEverySecond: true
            )

        case .unread(let unread):
            let headline = unread.count > 1 ? "\(unread.firstTitle) \(Copy.more(unread.count - 1))" : unread.firstTitle
            return BriefingRow(
                style: .unread,
                title: Copy.briefingUnread(unread.count),
                detail: "\(headline) · \(Format.time(unread.at, calendar))",
                action: .openBriefing
            )

        case .problem(let problem, let pending):
            let cause = Copy.briefingProblem(problem)
            return BriefingRow(
                style: .problem,
                title: Copy.briefingStopped,
                detail: pending > 0 ? "\(cause) · \(Copy.briefingPending(pending))" : cause,
                button: Button(title: Copy.openSettings, action: .openSettings, isEnabled: true),
                action: .openBriefing
            )
        }
    }
}

// MARK: - Copy and formatting

enum Copy {
    static let titleNeedsSetup = "설정 필요"
    static let titleAuthFailed = "토큰 확인"
    static let titleNothingOpen = "할 일 없음"
    static func titleOverdue(_ count: Int) -> String { "마감 지남 \(count)건" }
    static func titleOpen(_ count: Int) -> String { "할 일 \(count)건" }

    static let openCountCaption = "남은 업무"
    static let openCountUnknown = "–"
    static let openCountHelp = "업무 탭에서 보기"
    static let unreadBriefingCaption = "미확인 브리핑"
    static let unreadBriefingHelp = "브리핑 탭에서 보기"
    static let todaySection = "오늘"
    static let nextLabel = "다음"
    static func more(_ count: Int) -> String { "외 \(count)건" }
    static let overdue = "마감 지남"
    static let noDue = "마감 없음"
    static let working = "진행 중"
    static let needsSetup = "Dooray 연결이 필요해요"
    static let authFailed = "토큰이 맞지 않아요"
    static let openSettings = "설정 열기"
    static let loading = "불러오는 중"
    static let allDone = "남은 업무가 없어요"
    static let nothingToday = "오늘 할 일은 없어요"
    static let openDooray = "Dooray"
    static let settings = "설정"
    static let briefing = "브리핑"
    static let refresh = "새로고침 (⌘R)"
    static let quit = "종료"
    static func update(_ version: AppVersion) -> String { "업데이트 \(version)" }
    static let updateHelp = "새 버전 내려받기"

    static let badgeDot = "•"
    static func badgeUnread(_ count: Int) -> String { "새 요청 \(count)" }
    static let badgeProblem = "!"

    static let briefingTurnOn = "브리핑 켜기"
    static let briefingPromo = "놓치기 쉬운 요청을 모아 알려 줍니다"
    static let briefingDismiss = "닫기"
    static let briefingOutsideHours = "브리핑 · 업무 시간 밖"
    static func briefingRestarts(_ when: String) -> String { "\(when)에 다시 시작합니다" }
    static let briefingIdle = "브리핑 · 새 항목 없음"
    static func briefingChecked(_ time: String) -> String { "\(time) 확인" }
    static func briefingNextFull(_ time: String) -> String { "다음 전체 브리핑 \(time)" }
    static func briefingDetected(_ count: Int) -> String { "브리핑 · 새 요청 \(count)건 감지" }
    static func briefingRunsIn(minutes: Int) -> String { minutes > 0 ? "\(minutes)분 뒤에 확인합니다" : "곧 확인합니다" }
    static let briefingCheckNow = "지금 확인"
    static let briefingRunning = "브리핑 · 확인하는 중"
    /// `count`가 0이면 오늘 전체 브리핑이다.
    static func briefingElapsed(count: Int, elapsed: String) -> String {
        count > 0 ? "새 요청 \(count)건 · \(elapsed) 경과" : "오늘 전체 브리핑 · \(elapsed) 경과"
    }
    static func briefingUnread(_ count: Int) -> String { "브리핑 · 새 할 일 \(count)건" }
    static let briefingStopped = "브리핑 · 실행하지 못함"
    static func briefingPending(_ count: Int) -> String { "대기 \(count)건" }

    /// 패널 줄에 쓰는 원인 한 마디.
    static func briefingProblem(_ problem: BriefingProblem) -> String {
        switch problem {
        case .runnerMissing(let runner): "\(runnerName(runner)) 설치되지 않음"
        case .loginRequired(let runner): "\(runnerName(runner)) 로그인 필요"
        case .timedOut: "10분 안에 끝나지 않음"
        case .doorayAuth: "Dooray 토큰 확인 필요"
        case .runFailed: "AI 실행 실패"
        }
    }

    static func runnerName(_ runner: RunnerName) -> String {
        switch runner {
        case .claude: "Claude"
        case .codex: "Codex"
        }
    }

    static func filterNote(hidden: Int) -> String { "필터 적용 중 · 숨긴 업무 \(hidden)건" }
    static func userHiddenNote(_ count: Int) -> String { "직접 숨긴 업무 \(count)건" }
    static func staleGroup(count: Int, days: Int) -> String { "오래 밀린 업무 \(count)건 · \(days)일 넘게 마감 지남" }
    static let userHiddenHelp = "설정에서 숨긴 업무를 다시 볼 수 있어요"
    /// 설정 창 숨긴 목록의 기간. 다시 보이는 시각은 늘 0시이므로 날짜만 쓴다.
    static func hiddenUntil(_ until: Date?, now: Date, calendar: Calendar) -> String {
        guard let until else { return "마감이 바뀔 때까지" }
        return "\(Format.day(until, now: now, calendar: calendar, withWeekday: true))부터 다시 보임"
    }
    static func staleChoice(_ days: Int?) -> String { days.map { "\($0)일" } ?? "접지 않음" }
    static let noMilestone = "단계 없음"

    // 업무 고치기: 패널 우클릭 메뉴와 패널 안 카드.
    static let changeDueMenu = "마감일 변경"
    static let pickDueMenu = "날짜 고르기…"
    static let removeDueMenu = "마감 없애기"
    static let completeMenu = "완료로 바꾸기…"
    static let pickDueTitle = "새 마감일"
    static let pickDueTime = "시각"
    static let pickDuePreviousMonth = "이전 달"
    static let pickDueThisMonth = "이번 달"
    static let pickDueNextMonth = "다음 달"
    static let sortMenu = "정렬"
    static let pickDueConfirm = "바꾸기"
    static let completeTitle = "완료로 바꿀까요?"
    static let completeWarning = "담당자 모두의 상태가 완료로 바뀌어요."
    static let completeCommentPlaceholder = "남길 댓글 (선택)"
    static let completeConfirm = "완료로 바꾸기"
    static let editCancel = "취소"
    static let editUndo = "되돌리기"
    static let editOpenInDooray = "Dooray에서 열기"
    static let editDismiss = "닫기"

    static func duePreset(_ preset: DuePreset, due: Date, calendar: Calendar) -> String {
        let name = switch preset {
        case .tomorrow: "내일"
        case .thisFriday: "이번 주 금요일"
        case .nextMonday: "다음 주 월요일"
        case .inAWeek: "1주 뒤"
        }
        return "\(name) · \(Format.monthDay(due, calendar))"
    }

    /// 카드 머리의 업무 이름.
    static func editTarget(_ task: DoorayTask) -> String { "\(task.key) \(task.subject)" }

    static func editSending(_ task: DoorayTask, _ action: TaskEdit.Action) -> String {
        switch action {
        case .changeDue: "\(task.key) 마감을 바꾸는 중…"
        case .undoDue: "\(task.key) 마감을 되돌리는 중…"
        case .complete: "\(task.key) 완료로 바꾸는 중…"
        }
    }

    static func editOutcome(_ outcome: TaskEdit.Outcome, calendar: Calendar) -> String {
        switch outcome {
        case .moved(_, let after):
            guard let due = after.dueDate else { return "\(after.key) 마감을 없앴어요" }
            return "\(after.key) 마감을 옮겼어요 · \(Format.monthDay(due, calendar)) \(Format.time(due, calendar))"
        case .restored(let task):
            return "\(task.key) 마감을 되돌렸어요"
        case .completed(let task):
            return "\(task.key) 업무를 완료했어요"
        }
    }

    static func editFailure(_ task: DoorayTask, _ failure: TaskEdit.Failure) -> String {
        let what = switch failure.action {
        case .changeDue: "마감을 바꾸지 못했어요"
        case .undoDue: "마감을 되돌리지 못했어요"
        case .complete: failure.commented ? "댓글은 남겼지만 완료로 바꾸지 못했어요" : "완료로 바꾸지 못했어요"
        }
        let reason = switch failure.error {
        case .http(status: 403): "이 업무를 고칠 권한이 없어요"
        case .http(status: 404): "업무를 찾을 수 없어요"
        default: Copy.failure(failure.error)
        }
        return "\(task.key) \(what) · \(reason)"
    }

    static func updated(_ ago: String) -> String { "\(ago) 업데이트" }
    static func staleFooter(reason: String, fetchedAt: String) -> String {
        "업데이트 실패 · \(reason) · \(fetchedAt) 기준"
    }

    static func failure(_ error: DoorayError) -> String {
        switch error {
        case .unauthorized: authFailed
        case .rateLimited: "요청이 많아 잠시 쉬는 중"
        case .network: "네트워크 연결 없음"
        case .http(let status): "Dooray 서버 오류 (\(status))"
        case .api(_, let message): message.isEmpty ? "Dooray 오류" : "Dooray 오류: \(message)"
        case .invalidResponse: "응답 형식이 달라요"
        case .cancelled: ""
        case .conflict: "다른 사람이 먼저 마감을 바꿨어요"
        case .notApplied: "Dooray에 반영되지 않았어요"
        }
    }
}

/// Strings are built from calendar components, not a formatter, so they do not depend on the
/// machine's locale or 12-hour setting.
enum Format {
    /// 일요일부터. 달력의 요일 줄도 이 순서다.
    static let weekdays = ["일", "월", "화", "수", "목", "금", "토"]

    static func weekday(_ date: Date, _ calendar: Calendar) -> String {
        weekdays[calendar.component(.weekday, from: date) - 1] + "요일"
    }

    static func longDate(_ date: Date, _ calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return "\(parts.year ?? 0)년 \(parts.month ?? 0)월 \(parts.day ?? 0)일"
    }

    /// `12월 11일 (금)`. "내일" 같은 상대 표현을 쓰지 않는다. 메뉴 이름이 이미 그 말을 하기 때문이다.
    static func monthDay(_ date: Date, _ calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.month, .day, .weekday], from: date)
        return "\(parts.month ?? 0)월 \(parts.day ?? 0)일 (\(weekdays[(parts.weekday ?? 1) - 1]))"
    }

    /// `2026년 11월`. 날짜 고르기 달력의 제목.
    static func yearMonth(_ date: Date, _ calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month], from: date)
        return "\(parts.year ?? 0)년 \(parts.month ?? 0)월"
    }

    static func time(_ date: Date, _ calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    static func detail(_ item: AgendaItem, now: Date, calendar: Calendar) -> String {
        let key = item.task.key
        guard let due = item.task.dueDate else { return "\(key) · \(Copy.noDue)" }
        switch item.urgency {
        case .overdue:
            return "\(key) · \(Copy.overdue) · \(day(due, now: now, calendar: calendar, withWeekday: false)) \(time(due, calendar))"
        case .dueToday:
            return "\(key) · 오늘 \(time(due, calendar)) · \(remaining(until: due, now: now))"
        case .upcoming where item.task.state == .working:
            // 와이어프레임 01-1: 마감이 내일 이후인데 '오늘'에 있는 까닭을 밝힌다.
            return "\(key) · \(Copy.working) · \(when(due, now: now, calendar: calendar))"
        case .upcoming, .noDue:
            return "\(key) · \(when(due, now: now, calendar: calendar))"
        }
    }

    static func when(_ due: Date, now: Date, calendar: Calendar) -> String {
        "\(day(due, now: now, calendar: calendar, withWeekday: true)) \(time(due, calendar))"
    }

    /// `0:42`, `12:05`. 확인 중 경과 시간에 쓴다.
    static func stopwatch(_ seconds: TimeInterval) -> String {
        let total = max(Int(seconds), 0)
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    static func ago(_ date: Date, now: Date) -> String {
        let seconds = Int(now.timeIntervalSince(date))
        switch seconds {
        case ..<60: return "방금"
        case ..<3600: return "\(seconds / 60)분 전"
        case ..<86400: return "\(seconds / 3600)시간 전"
        default: return "\(seconds / 86400)일 전"
        }
    }

    private static func remaining(until due: Date, now: Date) -> String {
        let minutes = Int(due.timeIntervalSince(now)) / 60
        return minutes < 60 ? "\(max(minutes, 1))분 남음" : "\(minutes / 60)시간 남음"
    }

    static func day(_ date: Date, now: Date, calendar: Calendar, withWeekday: Bool) -> String {
        let offset = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: now),
            to: calendar.startOfDay(for: date)
        ).day
        switch offset {
        case 0: return "오늘"
        case -1: return "어제"
        case 1: return "내일"
        default: break
        }
        let parts = calendar.dateComponents([.year, .month, .day, .weekday], from: date)
        var text = "\(parts.month ?? 0)월 \(parts.day ?? 0)일"
        if parts.year != calendar.component(.year, from: now) {
            text = "\(parts.year ?? 0)년 " + text
        }
        if withWeekday, let weekday = parts.weekday {
            text += " (\(weekdays[weekday - 1]))"
        }
        return text
    }
}
