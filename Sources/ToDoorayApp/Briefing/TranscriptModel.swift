// Author: JunyoungJung · 2026-12-02
import Briefing
import Foundation

// 브리핑 탭에 보이는 모든 것은 저장된 기록과 시각으로 여기서 계산한다. 뷰는 이 값을 배치만 하고,
// 디버그 콘솔도 같은 값을 출력한다.

/// "전체" 또는 "미처리만".
enum TranscriptFilter: String, CaseIterable, Sendable {
    case all
    /// 처리함·할 일 아님 카드, 처리한 일 구역, 사용자 행동 버블을 숨긴다.
    case openOnly = "open"
}

/// 브리핑이 실행되는지 여부. 이 설정은 브리핑 설정 탭과 함께 들어오고, 그 전까지 앱은 `.off`를
/// 넘긴다.
enum BriefingStatus: Equatable, Sendable {
    case off
    case on(BriefingSettings)
}

/// 날짜 파일이 아니라 창에 속한 선택.
struct TranscriptOptions: Equatable, Sendable {
    var filter = TranscriptFilter.all
    /// 사용자가 펼친 이전 전체 브리핑. 가장 최근 전체 브리핑은 늘 펼쳐 둔다. 펼친 전날 안의 것도 여기에 둔다.
    var expandedFull: Set<UUID> = []
    /// 맨 위의 전날 줄을 그 자리에서 펼쳤다. 보고 있는 날짜는 그대로다.
    var previousDayOpen = false
    /// 이 시각 뒤에 만든 브리핑은 사용자에게 새 브리핑이다. nil이면 표시를 그리지 않는다.
    var seenUntil: Date?
}

// MARK: - 줄

/// 대화 화면의 줄이나 버블 하나. 위에서 아래 순서.
enum TranscriptRow: Equatable, Identifiable {
    /// `오늘 · 12월 2일 수요일`
    case dayHeader(String)
    /// 보고 있는 날짜의 전날. 누르면 그 자리에서 펼치고, 그날의 줄을 들여 써서 그 아래에 둔다.
    case previousDay(PreviousDay)
    /// 전날 아직 미처리인 할 일. 맨 위에 한 번 보여 준다.
    case carriedOver(CarriedOver)
    /// 그날 가장 최근 것보다 이전의 전체 브리핑. 접는 줄 하나이고, 펼치면 그 아래에 브리핑을 들여 쓴다.
    case earlierFull(EarlierFull)
    case realtime(RealtimeBubble)
    case full(FullBubble)
    /// 내가 누른 행동. 보낸 메시지처럼 오른쪽에 둔다.
    case action(ActionBubble)
    /// 메모리 확인 요청. 오늘 화면에만 있고, 답하거나 "묻지 않기"를 누르면 사라진다.
    case question(QuestionBubble)
    /// "할 일 아님"을 누른 뒤 판단 규칙을 제안하는 버블. 그 행동 바로 뒤에 놓인다.
    case ruleSuggestion(RuleSuggestionBubble)
    /// 만드는 중인 브리핑의 단계. 오늘 화면 맨 아래에 두고, 실행이 끝나면 그 자리에 브리핑이 온다.
    case progress(ProgressBubble)
    /// `여기부터 새 브리핑`
    case newMarker
    /// 새 항목을 찾지 못한 실시간 실행. 얇은 구분선으로 보여 준다.
    case quietRun(String)
    /// 업무 시간이 끝났음을 얇은 구분선으로 보여 준다.
    case workEnded(String)
    case empty(EmptyState)

    /// 디버그 콘솔이 출력하는 이름.
    var kind: String {
        switch self {
        case .dayHeader: "dayHeader"
        case .previousDay: "previousDay"
        case .carriedOver: "carriedOver"
        case .earlierFull: "earlierFull"
        case .realtime: "realtime"
        case .full: "full"
        case .action: "action"
        case .question: "question"
        case .ruleSuggestion: "ruleSuggestion"
        case .progress: "progress"
        case .newMarker: "newMarker"
        case .quietRun: "quietRun"
        case .workEnded: "workEnded"
        case .empty: "empty"
        }
    }

    /// "만드는 중" 줄의 `id`. 이 줄이 생기면 탭이 맨 아래로 스크롤한다.
    static let progressRowID = "progress"

    /// 브리핑 버블 줄의 `id`. 알림을 눌러 창을 열 때 이 줄로 스크롤한다.
    static func briefingRowID(_ id: UUID) -> String { "briefing-\(id)" }

    var id: String {
        switch self {
        case .dayHeader: "dayHeader"
        case .previousDay: "previousDay"
        case .carriedOver: "carriedOver"
        case .earlierFull(let row): Self.briefingRowID(row.id)
        case .realtime(let bubble): Self.briefingRowID(bubble.id)
        case .full(let bubble): Self.briefingRowID(bubble.id)
        case .action(let bubble): "action-\(bubble.index)"
        case .question(let bubble): "question-\(bubble.topic.kind.rawValue)-\(bubble.topic.name)"
        case .ruleSuggestion: "ruleSuggestion"
        case .progress: Self.progressRowID
        case .newMarker: "newMarker"
        case .quietRun(let text): "quiet-\(text)"
        case .workEnded: "workEnded"
        case .empty: "empty"
        }
    }

    /// 줄 안의 카드. 보이는 순서. 펼친 전날의 카드는 보고 있는 날짜의 것이 아니므로 넣지 않는다.
    var cards: [TodoCard] {
        switch self {
        case .carriedOver(let group): group.cards
        case .earlierFull(let full): full.body?.cards ?? []
        case .realtime(let bubble): bubble.cards
        case .full(let bubble): bubble.cards
        default: []
        }
    }
}

struct PreviousDay: Equatable {
    var day: LocalDay
    /// `어제 · 12월 1일 화요일`
    var title: String
    /// `브리핑 6회 · 미처리 1건 남음`
    var summary: String
    /// 펼쳤으면 그날의 줄(읽기 전용), 접혀 있으면 nil.
    var rows: [TranscriptRow]? = nil

    var isOpen: Bool { rows != nil }
}

struct CarriedOver: Equatable {
    /// `브리핑 · 어제에서 넘어온 미처리 1건`
    var label: String
    var cards: [TodoCard]
}

/// "만드는 중" 메시지 (와이어프레임 01-8 C-2). 묶음 하나에 메시지 상자 하나, 그 안에 단계 목록.
struct ProgressBubble: Equatable {
    struct Step: Equatable, Identifiable {
        var id: RunProgress.Step
        /// `Claude가 Slack 조회 중…`. 지금 단계는 끝에 "중…"을 붙인다.
        var name: String
        /// `48건`, `3번`. 셀 것이 없으면 nil.
        var meta: String?
        var state: RunProgress.ItemState
    }

    /// `브리핑 · 전체 · 만드는 중`
    var label: String
    /// `오늘 전체 브리핑`
    var title: String
    /// `4/5 단계`
    var detail: String
    var steps: [Step]

    init(_ progress: RunProgress) {
        label = BriefingCopy.label(progress.kind, time: BriefingCopy.making)
        title = BriefingCopy.progressTitle(progress.kind, requests: progress.requestCount)
        detail = BriefingCopy.stepCount(progress.number, of: progress.total)
        steps = progress.items.enumerated().map { index, item in
            let state = progress.state(at: index)
            let name = BriefingCopy.stepName(item.step, runner: progress.runner, judgedByJev: progress.judgedByJev)
            return Step(
                id: item.step,
                name: state == .now ? BriefingCopy.stepNow(name) : name,
                meta: item.count.map { BriefingCopy.stepMeta(item.step, count: $0) },
                state: state
            )
        }
    }
}

struct EarlierFull: Equatable {
    var id: UUID
    /// `전체 브리핑 · 09:30`
    var title: String
    /// `미처리 1 · 처리 0`
    var summary: String
    /// 펼쳤으면 그 브리핑, 접혀 있으면 nil.
    var body: FullBubble? = nil

    var isOpen: Bool { body != nil }
}

struct RealtimeBubble: Equatable {
    var id: UUID
    /// `브리핑 · 실시간 · 11:20`
    var label: String
    /// `새 할 일 2건`
    var title: String
    var cards: [TodoCard]
}

struct FullBubble: Equatable {
    struct Chip: Equatable {
        enum Style: Equatable { case strong, plain, dashed }
        var text: String
        var style: Style
    }

    struct HandledLine: Equatable {
        var sources: [Source]
        var text: String
        /// 글을 누르면 여는 첫 원문(`SourceLinks`). 메일만 있으면 nil이다.
        var link: URL?
    }

    /// 대화 요약 한 건.
    struct DigestRow: Equatable {
        var source: Source
        var place: String
        var text: String
        /// 장소 이름을 누르면 여는 그 대화의 원문. 메일과 근거를 모르는 예전 요약은 nil이다.
        var link: URL?
    }

    var id: UUID
    /// `브리핑 · 전체 · 15:30`
    var label: String
    /// `12/2(수) 15:30 기준`
    var headline: String
    var chips: [Chip]
    /// `미처리 할 일 2건`
    var todosTitle: String
    /// 기한이 지난 카드가 먼저.
    var cards: [TodoCard]
    /// 필터로 숨겼거나 처리한 일이 없으면 nil.
    var handledTitle: String?
    var handled: [HandledLine]
    /// `방 1 · 프로젝트 1`. 대화 요약이 없으면 nil.
    var digestSummary: String?
    /// 요약 카드 하나에 하나. 메신저, 업무, 메일, Slack 순서다.
    var digests: [DigestRow]
    /// 실행이 읽은 범위, 그다음 읽지 못한 범위.
    var coverage: [String]
}

struct ActionBubble: Equatable {
    /// 그날 행동 목록에서의 위치. 같은 행동 두 개도 구별한다.
    var index: Int
    /// `처리함 · 앱 버전 확인`
    var text: String
    var time: String
}

struct EmptyState: Equatable {
    enum Kind: String, Equatable {
        /// 브리핑이 꺼져 있음.
        case off
        /// 켜져 있고, 오늘이며, 아직 실행된 것이 없음.
        case waiting
        /// 켜져 있지만 오늘은 쉬는 날이거나 업무 시간이 끝났음.
        case resting
        /// 브리핑이 없는 지난 날짜.
        case noRecord
        /// "미처리만"에서 모든 카드를 처리했음.
        case allClear
        /// 날짜 파일을 읽지 못했음.
        case loadFailed
    }

    enum Action: Equatable {
        case turnOn
        case briefNow
        case openSettings
        case changeHours
        case showDay(LocalDay)
    }

    struct Button: Equatable {
        var title: String
        var action: Action
        /// 브리핑 켜기처럼 이후 버전에서 들어오는 기능이면 false.
        var isEnabled: Bool
    }

    var kind: Kind
    var title: String
    var message: String?
    var buttons: [Button] = []
    var note: String?
}

// MARK: - 카드

/// 할 일 하나를 카드로 만든 값. 어디에 나오든 같은 방법으로 만든다.
struct TodoCard: Equatable, Identifiable {
    enum State: Equatable {
        case open
        case done(at: Date)
        case notTodo(at: Date)
    }

    /// 왼쪽 막대: 기한 있음, 기한 지남, 없음. 처리한 카드는 늘 회색.
    enum Bar: Equatable { case due, overdue, none }

    enum Badge: Equatable { case new, reportedBefore }

    struct SourceLink: Equatable {
        var label: String
        var url: URL
    }

    /// 대화 화면 안에서 유일하다. 버블과 할 일의 첫 참조로 만든다.
    var id: String
    /// 카드 버튼이 다루는 대상. 할 일의 첫 참조.
    var ref: ItemRef
    /// 참조 순서대로 출처마다 하나.
    var sources: [Source]
    var title: String
    /// 적힌 기한에 `까지`를 붙인 글. `12/3(목)까지`, `12/3(목) 14:00까지 · 1시간 지남`. 적힌 기한이 없으면 nil.
    var due: String?
    var nextAction: String
    /// `예시-프로젝트/12 · 14:02`
    var origin: String
    var links: [SourceLink]
    /// 제목을 누르면 여는 첫 원문. 원문이 없으면(메일만) nil이고 제목을 누를 수 없다.
    var titleLink: URL? { links.first?.url }
    var state: State
    /// 처리한 카드의 `처리함 · 11:42`.
    var stateText: String?
    var bar: Bar
    var badge: Badge?
    /// 누르기 전까지 한 줄. 지난 날짜와 넘어온 미처리 묶음에 쓴다.
    var isCompact: Bool
    /// 오늘 카드만 행동을 받는다. 지난 기록은 읽기 전용이다.
    var isActionable: Bool

    var isOpen: Bool { state == .open }
    var isOverdue: Bool { bar == .overdue }
}

// MARK: - 입력

/// 기록이 있는 전날. 보고 있는 날짜의 맨 위에 쓰도록 요약한 값.
/// 펼친 전날을 그리는 데 쓰는 것. `carryover`는 그날보다 앞서 기록이 있는 날짜에서 온 것으로,
/// 그날 카드의 '이전에 알림' 표시를 날짜를 옮겨 볼 때와 같게 만든다.
struct EarlierDay: Equatable, Sendable {
    var record: DayRecord
    var carryover: Carryover?
}

struct Carryover: Equatable, Sendable {
    var day: LocalDay
    var briefingCount: Int
    /// 그날 할 일로 알린 모든 참조.
    var reportedRefs: Set<ItemRef>
    /// 그날이 끝날 때 아직 미처리인 할 일. 하나씩, 처음 알린 순서로.
    var openTodos: [Todo]

    init(day: LocalDay, briefingCount: Int, reportedRefs: Set<ItemRef>, openTodos: [Todo]) {
        self.day = day
        self.briefingCount = briefingCount
        self.reportedRefs = reportedRefs
        self.openTodos = openTodos
    }

    init(previous record: DayRecord) {
        let ledger = ActionLedger(record.actions)
        let todos = TodoMerge.latestOfEach(record.briefings.sorted(by: { $0.createdAt < $1.createdAt }).flatMap(\.todos))
        self.init(
            day: record.day,
            briefingCount: record.briefings.count,
            reportedRefs: record.reportedRefs,
            openTodos: todos.filter { ledger.state(of: $0.refs) == .open }
        )
    }
}

/// 사용자 행동을 순서대로 다시 적용해 항목마다 상태를 정한다. `undo`는 그 참조에 아직 유효한 가장
/// 최근 행동을 취소한다.
struct ActionLedger {
    private var stacks: [ItemRef: [UserAction]] = [:]

    init(_ actions: [UserAction]) {
        for action in actions {
            switch action.kind {
            case .done, .notTodo:
                stacks[action.ref, default: []].append(action)
            case .undo:
                _ = stacks[action.ref]?.popLast()
            }
        }
    }

    /// `refs`로 알려진 항목의 상태. 여러 참조에 행동이 있으면 가장 최근 것을 따르므로, 합친 카드의
    /// 어느 쪽을 처리해도 카드 전체가 처리된다.
    func state(of refs: [ItemRef]) -> TodoCard.State {
        var latest: UserAction?
        for ref in refs {
            guard let action = stacks[ref]?.last else { continue }
            if latest == nil || action.at >= latest!.at { latest = action }
        }
        switch latest?.kind {
        case .done: return .done(at: latest!.at)
        case .notTodo: return .notTodo(at: latest!.at)
        case .undo, nil: return .open
        }
    }
}

enum TodoMerge {
    /// 항목마다 한 번만 남긴다. 앞의 할 일과 참조를 공유하는 뒤의 할 일이 앞의 자리에서 그것을
    /// 대신한다.
    static func latestOfEach(_ todos: [Todo]) -> [Todo] {
        var kept: [Todo] = []
        var indexByRef: [ItemRef: Int] = [:]
        for todo in todos {
            if let index = todo.refs.lazy.compactMap({ indexByRef[$0] }).first {
                kept[index] = todo
                for ref in todo.refs { indexByRef[ref] = index }
            } else {
                for ref in todo.refs { indexByRef[ref] = kept.count }
                kept.append(todo)
            }
        }
        return kept
    }
}

// MARK: - 모델

enum TranscriptModel {
    /// 하루치 줄을 만든다.
    ///
    /// - `record`: 보고 있는 날짜의 파일.
    /// - `carryover`: 기록이 있는 전날. 없으면 nil.
    /// - `webBase`: Dooray 원문 링크(업무·메신저)에 쓰는 테넌트 주소. 설정 전에는 nil.
    /// - `memory`: 확인 요청 버블을 만드는 메모리. 확인 요청은 오늘 화면에만 보인다.
    /// - `suggestion`: "할 일 아님" 뒤의 판단 규칙 제안. 창에만 있는 상태다.
    /// - `progress`: 만드는 중인 브리핑의 단계. 오늘 화면 맨 아래에 "만드는 중" 메시지로 둔다.
    /// `previous`는 전날을 펼쳐 그릴 때 쓴다. 전날 줄을 펼쳤을 때(`options.previousDayOpen`)만 읽는다.
    static func make(
        record: DayRecord,
        carryover: Carryover?,
        previous: EarlierDay? = nil,
        options: TranscriptOptions = TranscriptOptions(),
        status: BriefingStatus = .off,
        webBase: URL?,
        memory: Memory = Memory(),
        suggestion: RuleSuggestion? = nil,
        progress: RunProgress? = nil,
        now: Date,
        timeZone: TimeZone
    ) -> [TranscriptRow] {
        let today = LocalDay(containing: now, in: timeZone)
        let builder = CardBuilder(
            ledger: ActionLedger(record.actions),
            shownDay: record.day,
            isToday: record.day == today,
            webBase: webBase,
            now: now,
            timeZone: timeZone
        )
        let openOnly = options.filter == .openOnly
        var rows: [TranscriptRow] = []

        if let carryover {
            let earlierRows = options.previousDayOpen
                ? previous.map { previousDayRows($0, options: options, status: status, webBase: webBase, now: now, timeZone: timeZone) }
                : nil
            rows.append(.previousDay(PreviousDay(
                day: carryover.day,
                title: BriefingFormat.dayHeader(carryover.day, today: today),
                summary: BriefingCopy.previousDaySummary(briefings: carryover.briefingCount, open: carryover.openTodos.count),
                rows: earlierRows
            )))
            // 보고 있는 날짜에 다시 알린 항목은 넘기지 않고 그쪽에 보여 준다.
            let reportedHere = record.reportedRefs
            let carried = carryover.openTodos.filter { $0.refs.allSatisfy { !reportedHere.contains($0) } }
            let cards = carried
                .map { builder.card($0, in: "carried", badge: nil, compact: true) }
                .filter { !openOnly || $0.isOpen }
            if !cards.isEmpty {
                rows.append(.carriedOver(CarriedOver(
                    label: BriefingCopy.carriedOver(from: carriedDayName(carryover.day, shownDay: record.day, today: today), count: carried.count),
                    cards: cards
                )))
            }
        }

        rows.append(.dayHeader(BriefingFormat.dayHeader(record.day, today: today)))
        rows += events(
            record: record,
            builder: builder,
            carryover: carryover,
            options: options,
            status: status,
            memory: record.day == today ? memory : Memory(),
            // 제안은 그 "할 일 아님" 행동 바로 뒤에 붙으므로, 행동을 누른 날의 오늘 화면에만 둔다.
            // 창을 연 채 날짜가 바뀌면 어제의 제안은 그 행동 없이 홀로 남지 않게 거둔다.
            suggestion: suggestion.flatMap { record.day == today && LocalDay(containing: $0.at, in: timeZone) == today ? $0 : nil },
            now: now,
            timeZone: timeZone
        )

        // 만드는 중이면 빈 화면 안내 대신 그 메시지를 둔다.
        if let progress, record.day == today {
            rows.append(.progress(ProgressBubble(progress)))
        } else if let empty = emptyState(record: record, rows: rows, carryover: carryover, options: options, status: status, today: today, now: now, timeZone: timeZone) {
            rows.append(.empty(empty))
        }
        return rows
    }

    /// 펼친 전날의 줄. 날짜를 옮겨 그날을 볼 때와 같이 읽기 전용 카드로 만든다. 확인 요청, 판단 규칙 제안,
    /// '여기부터 새 브리핑'은 보고 있는 날짜에만 있으므로 넣지 않는다.
    private static func previousDayRows(
        _ previous: EarlierDay,
        options: TranscriptOptions,
        status: BriefingStatus,
        webBase: URL?,
        now: Date,
        timeZone: TimeZone
    ) -> [TranscriptRow] {
        let builder = CardBuilder(
            ledger: ActionLedger(previous.record.actions),
            shownDay: previous.record.day,
            isToday: false,
            webBase: webBase,
            now: now,
            timeZone: timeZone
        )
        var earlierOptions = options
        earlierOptions.seenUntil = nil
        return events(
            record: previous.record,
            builder: builder,
            carryover: previous.carryover,
            options: earlierOptions,
            status: status,
            memory: Memory(),
            suggestion: nil,
            now: now,
            timeZone: timeZone
        )
    }

    /// 날짜 파일에 있는 줄을 시간 순서로 만든다: 브리핑, 확인 요청, 내 행동과 판단 규칙 제안, 새 브리핑
    /// 표시, 업무 시간 종료.
    private static func events(
        record: DayRecord,
        builder: CardBuilder,
        carryover: Carryover?,
        options: TranscriptOptions,
        status: BriefingStatus,
        memory: Memory,
        suggestion: RuleSuggestion?,
        now: Date,
        timeZone: TimeZone
    ) -> [TranscriptRow] {
        let openOnly = options.filter == .openOnly
        let briefings = record.briefings.enumerated()
            .sorted { ($0.element.createdAt, $0.offset) < ($1.element.createdAt, $1.offset) }
            .map(\.element)
        let newestFull = briefings.last { $0.kind == .full }
        let titles = Self.titles(of: (carryover?.openTodos ?? []) + briefings.flatMap(\.todos))

        var timed: [(at: Date, order: Int, row: TranscriptRow)] = []
        var reportedSoFar = carryover?.reportedRefs ?? []
        var markerPlaced = false
        let seenBriefings = options.seenUntil.map { seen in briefings.contains { $0.createdAt <= seen } } ?? false

        for (offset, briefing) in briefings.enumerated() {
            if let seen = options.seenUntil, seenBriefings, !markerPlaced, briefing.createdAt > seen {
                timed.append((briefing.createdAt, offset * 2, .newMarker))
                markerPlaced = true
            }
            let row = Self.row(
                for: briefing,
                builder: builder,
                reportedBefore: reportedSoFar,
                newestFull: newestFull,
                options: options,
                timeZone: timeZone
            )
            if let row {
                timed.append((briefing.createdAt, offset * 2 + 1, row))
            }
            reportedSoFar.formUnion(briefing.todos.flatMap(\.refs))
        }

        // 확인 요청은 물은 시각에 둔다. 어제 이전에 물은 것은 오늘 맨 앞에 둔다.
        let questionBase = briefings.count * 2
        let dayStart = record.day.date(at: ClockTime(hour: 0, minute: 0)!, in: timeZone)
        for (index, ask) in memory.asks.enumerated() {
            let bubble = QuestionBubble.make(ask, memory: memory, shownDay: record.day, timeZone: timeZone)
            timed.append((max(ask.at, dayStart), questionBase + index, .question(bubble)))
        }

        let base = questionBase + memory.asks.count
        if !openOnly {
            for (index, action) in record.actions.enumerated() {
                let title = titles[action.ref] ?? action.ref.description
                timed.append((action.at, base + index, .action(ActionBubble(
                    index: index,
                    text: BriefingCopy.userAction(action.kind, title: title),
                    time: BriefingFormat.time(action.at, in: timeZone)
                ))))
            }
        }
        if let suggestion {
            let bubble = RuleSuggestionBubble.make(suggestion, shownDay: record.day, timeZone: timeZone)
            timed.append((suggestion.at, base + record.actions.count, .ruleSuggestion(bubble)))
        }

        if case .on(let settings) = status,
           let window = settings.workHours.window(on: record.day, in: timeZone), window.upperBound < now {
            timed.append((window.upperBound, Int.max, .workEnded(BriefingCopy.workEnded(time: BriefingFormat.time(window.upperBound, in: timeZone)))))
        }

        // 같은 시각이면 브리핑이 행동보다 앞선다. 행동은 브리핑에 대한 응답이기 때문이다.
        return timed.sorted { ($0.at, $0.order) < ($1.at, $1.order) }.map(\.row)
    }

    private static func row(
        for briefing: Briefing,
        builder: CardBuilder,
        reportedBefore: Set<ItemRef>,
        newestFull: Briefing?,
        options: TranscriptOptions,
        timeZone: TimeZone
    ) -> TranscriptRow? {
        let openOnly = options.filter == .openOnly
        let time = BriefingFormat.time(briefing.createdAt, in: timeZone)
        let scope = briefing.id.uuidString

        switch briefing.kind {
        case .realtime:
            guard !briefing.todos.isEmpty else {
                return .quietRun(BriefingCopy.quietRun(time: time))
            }
            let cards = briefing.todos
                .map { builder.card($0, in: scope, badge: nil, compact: !builder.isToday) }
                .filter { !openOnly || $0.isOpen }
            guard !cards.isEmpty else { return nil }
            return .realtime(RealtimeBubble(
                id: briefing.id,
                label: BriefingCopy.label(.realtime, time: time),
                title: BriefingCopy.newTodos(briefing.todos.count),
                cards: cards
            ))

        case .full:
            let allCards = briefing.todos.map { todo in
                let seen = todo.refs.contains(where: reportedBefore.contains)
                return builder.card(todo, in: scope, badge: seen ? .reportedBefore : .new, compact: !builder.isToday)
            }
            let openCount = allCards.count(where: \.isOpen)
            // 기한 지난 것을 먼저, 나머지는 실행이 정한 순서대로.
            let ordered = allCards.filter { $0.isOverdue && $0.isOpen } + allCards.filter { !($0.isOverdue && $0.isOpen) }
            let cards = ordered.filter { !openOnly || $0.isOpen }
            let showHandled = !openOnly && !briefing.handled.isEmpty
            let bubble = FullBubble(
                id: briefing.id,
                label: BriefingCopy.label(.full, time: time),
                headline: BriefingCopy.fullHeadline("\(BriefingFormat.shortDay(LocalDay(containing: briefing.createdAt, in: timeZone))) \(time)"),
                chips: chips(briefing, openCount: openCount),
                todosTitle: BriefingCopy.openTodos(openCount),
                cards: cards,
                handledTitle: showHandled ? BriefingCopy.handledItems(briefing.handled.count) : nil,
                handled: showHandled ? briefing.handled.map { handledLine($0, builder: builder) } : [],
                digestSummary: digestSummary(briefing.digests),
                digests: orderedDigests(briefing.digests).map { digestRow($0, builder: builder) },
                coverage: coverageLines(briefing.coverage)
            )
            guard let newestFull, newestFull.id != briefing.id else { return .full(bubble) }
            // 이전 전체 브리핑은 접는 줄 하나다. 펼쳐도 줄은 그대로 두고 그 아래에 브리핑을 들여 쓴다.
            return .earlierFull(EarlierFull(
                id: briefing.id,
                title: BriefingCopy.earlierFull(time: time),
                summary: earlierFullSummary(briefing, newest: newestFull, timeZone: timeZone),
                body: options.expandedFull.contains(briefing.id) ? bubble : nil
            ))
        }
    }

    /// 이전 전체 브리핑 줄의 요약: 그 브리핑의 할 일과 처리한 일 가운데 그날 가장 최근 전체 브리핑에
    /// 없는 것의 수. 전체 브리핑은 매번 그날 받은 것을 처음부터 다시 읽으므로 대개 모두 들어 있고,
    /// 그러면 펼쳐도 아래의 최근 브리핑과 거의 같다는 것을 미리 알려 준다. 참조로 비교하므로 참조가
    /// 없는 항목은 세지 않는다.
    private static func earlierFullSummary(_ earlier: Briefing, newest: Briefing, timeZone: TimeZone) -> String {
        let newestRefs = Set(newest.todos.flatMap(\.refs) + newest.handled.flatMap(\.refs))
        func isMissing(_ refs: [ItemRef]) -> Bool {
            !refs.isEmpty && !refs.contains(where: newestRefs.contains)
        }
        return BriefingCopy.earlierFullSummary(
            newestTime: BriefingFormat.time(newest.createdAt, in: timeZone),
            missingTodos: earlier.todos.count { isMissing($0.refs) },
            missingHandled: earlier.handled.count { isMissing($0.refs) }
        )
    }

    // MARK: 전체 브리핑 구성

    private static func chips(_ briefing: Briefing, openCount: Int) -> [FullBubble.Chip] {
        var chips = [
            FullBubble.Chip(text: BriefingCopy.openChip(openCount), style: .strong),
            FullBubble.Chip(text: BriefingCopy.handledChip(briefing.handled.count), style: .plain),
        ]
        let unavailable = Source.coverageOrder.filter { briefing.coverage.unavailable[$0] != nil }
        if !unavailable.isEmpty {
            let names = unavailable.map(BriefingCopy.sourceName).joined(separator: ", ")
            chips.append(FullBubble.Chip(text: BriefingCopy.unavailableChip(names), style: .dashed))
        }
        return chips
    }

    private static func handledLine(_ handled: Handled, builder: CardBuilder) -> FullBubble.HandledLine {
        FullBubble.HandledLine(
            sources: sources(handled.refs),
            text: BriefingCopy.handledLine(summary: handled.summary, evidence: handled.evidence, place: handled.place),
            link: builder.firstLink(handled.refs)
        )
    }

    private static func digestRow(_ digest: Digest, builder: CardBuilder) -> FullBubble.DigestRow {
        FullBubble.DigestRow(source: digest.source, place: digest.place, text: digest.text, link: builder.firstLink(digest.refs))
    }

    private static func digestSummary(_ digests: [Digest]) -> String? {
        guard !digests.isEmpty else { return nil }
        return Source.digestOrder.compactMap { source in
            let count = digests.count { $0.source == source }
            return count > 0 ? BriefingCopy.digestCount(source, count) : nil
        }
        .joined(separator: " · ")
    }

    private static func orderedDigests(_ digests: [Digest]) -> [Digest] {
        Source.digestOrder.flatMap { source in digests.filter { $0.source == source } }
    }

    private static func coverageLines(_ coverage: Coverage) -> [String] {
        let checked = Source.coverageOrder.compactMap { source in
            coverage.checked[source].map { BriefingCopy.checked(source, $0) }
        }
        var lines = [checked.isEmpty ? BriefingCopy.nothingChecked : checked.joined(separator: " · ")]
        for source in Source.coverageOrder {
            if let reason = coverage.unavailable[source] {
                lines.append(BriefingCopy.unavailable(source, reason: reason))
            }
        }
        lines += coverage.partial.map(BriefingCopy.partial)
        lines += coverage.excluded.map(MemoryCopy.excluded)
        if let note = coverage.memory {
            if let learned = MemoryCopy.learned(note.learned) { lines.append(learned) }
            if !note.asked.isEmpty { lines.append(MemoryCopy.asked(note.asked, waiting: note.waiting)) }
            if let reason = note.refused { lines.append(MemoryCopy.refused(reason)) }
        }
        return lines
    }

    // MARK: 도우미

    /// 행동 버블에 쓰는 제목. 그 참조를 가진 가장 최근 할 일에서 가져온다.
    private static func titles(of todos: [Todo]) -> [ItemRef: String] {
        var titles: [ItemRef: String] = [:]
        for todo in todos {
            for ref in todo.refs { titles[ref] = todo.title }
        }
        return titles
    }

    /// `어제`. 이전 기록이 바로 전날이 아니면 짧은 날짜.
    private static func carriedDayName(_ day: LocalDay, shownDay: LocalDay, today: LocalDay) -> String {
        day == shownDay.adding(days: -1) && shownDay == today ? BriefingCopy.yesterday : BriefingFormat.shortDay(day)
    }

    /// 참조 순서대로 출처마다 하나.
    static func sources(_ refs: [ItemRef]) -> [Source] {
        var sources: [Source] = []
        for ref in refs where !sources.contains(ref.source) {
            sources.append(ref.source)
        }
        return sources
    }

    // MARK: 빈 상태

    private static func emptyState(
        record: DayRecord,
        rows: [TranscriptRow],
        carryover: Carryover?,
        options: TranscriptOptions,
        status: BriefingStatus,
        today: LocalDay,
        now: Date,
        timeZone: TimeZone
    ) -> EmptyState? {
        guard record.briefings.isEmpty else {
            let hasOpenCard = rows.contains { row in row.cards.contains(where: \.isOpen) }
            guard options.filter == .openOnly, !hasOpenCard else { return nil }
            return EmptyState(kind: .allClear, title: BriefingCopy.allClearTitle)
        }
        guard record.day == today else {
            return EmptyState(kind: .noRecord, title: BriefingCopy.noRecordTitle)
        }
        guard case .on(let settings) = status else {
            return EmptyState(
                kind: .off,
                title: BriefingCopy.offTitle,
                message: BriefingCopy.offMessage,
                buttons: [EmptyState.Button(title: BriefingCopy.turnOn, action: .turnOn, isEnabled: false)],
                note: BriefingCopy.offNote
            )
        }
        let schedule = Schedule(settings: settings, now: now, timeZone: timeZone)
        if let nextFull = schedule.nextFullRunToday {
            return EmptyState(
                kind: .waiting,
                title: BriefingCopy.waitingTitle,
                message: BriefingCopy.waitingMessage(nextFull: BriefingFormat.time(nextFull, in: timeZone)),
                buttons: [
                    EmptyState.Button(title: BriefingCopy.briefNow, action: .briefNow, isEnabled: true),
                    EmptyState.Button(title: BriefingCopy.showSettings, action: .openSettings, isEnabled: true),
                ],
                note: BriefingCopy.briefNowNote
            )
        }
        var buttons: [EmptyState.Button] = []
        if let carryover {
            buttons.append(EmptyState.Button(
                title: BriefingCopy.showDay(BriefingFormat.weekdayName(carryover.day)),
                action: .showDay(carryover.day),
                isEnabled: true
            ))
        }
        buttons.append(EmptyState.Button(title: BriefingCopy.changeHours, action: .changeHours, isEnabled: false))
        return EmptyState(
            kind: .resting,
            title: BriefingCopy.restingTitle,
            message: schedule.nextStartText.map(BriefingCopy.restingMessage),
            buttons: buttons,
            note: BriefingCopy.restingNote
        )
    }
}

// MARK: - 아래 줄

/// 대화 화면 아래 줄. 업무 탭에 브리핑 줄이 없으므로 브리핑 상태도 이 줄이 보인다(와이어프레임 01-4).
/// 실행하지 못함 → 확인하는 중 → 새 요청 감지 → 평소 순서로 하나만 보인다.
struct TranscriptFooter: Equatable {
    enum Button: Equatable {
        /// "지금 브리핑": 오늘 전체 브리핑을 바로 실행한다. 업무 시간 밖에도 누를 수 있다.
        case briefNow(enabled: Bool)
        /// "지금 확인": 새 요청의 대기 시간을 건너뛰고 바로 확인한다.
        case checkNow
        case openSettings
    }

    var title: String
    var detail: String?
    var button: Button = .briefNow(enabled: false)
    /// 브리핑이 멈췄다. 제목을 오류 색으로 쓴다.
    var isProblem = false
    /// 경과 시간을 보여 주므로 매초 다시 만든다.
    var ticksEverySecond = false

    /// `progress`가 있으면 브리핑을 만드는 중이다. 읽지 않은 브리핑이 상태를 가려도 만드는 중으로
    /// 보여 주고, 실행이 멈춘 문제만 그보다 앞선다.
    static func make(
        status: BriefingStatus, state: BriefingState, progress: RunProgress? = nil, now: Date, timeZone: TimeZone
    ) -> TranscriptFooter {
        if let progress {
            if case .problem = state {} else {
                return making(
                    count: progress.requestCount, startedAt: progress.startedAt,
                    step: BriefingCopy.stepCount(progress.number, of: progress.total), now: now
                )
            }
        }
        switch state {
        case .problem(let problem, let pending):
            let cause = Copy.briefingProblem(problem)
            return TranscriptFooter(
                title: Copy.briefingStopped,
                detail: pending > 0 ? "\(cause) · \(Copy.briefingPending(pending))" : cause,
                button: .openSettings,
                isProblem: true
            )
        case .running(let count, let startedAt):
            return making(count: count, startedAt: startedAt, step: nil, now: now)
        case .detected(let count, let runAt):
            let minutes = Int((runAt.timeIntervalSince(now) / 60).rounded(.up))
            return TranscriptFooter(
                title: Copy.briefingDetected(count),
                detail: Copy.briefingRunsIn(minutes: minutes),
                button: .checkNow
            )
        case .off, .outsideHours, .idle, .unread:
            return schedule(status: status, now: now, timeZone: timeZone)
        }
    }

    /// 만드는 중: `오늘 전체 브리핑을 만드는 중` / `4/5 단계 · 0:27 경과`. 진행 막대는 없다.
    private static func making(count: Int, startedAt: Date, step: String?, now: Date) -> TranscriptFooter {
        TranscriptFooter(
            title: Copy.briefingMaking(count: count),
            detail: Copy.briefingElapsed(step: step, elapsed: Format.stopwatch(now.timeIntervalSince(startedAt))),
            button: .briefNow(enabled: false),
            ticksEverySecond: true
        )
    }

    /// 평소의 아래 줄: 다음 실행 시각과 실시간 감시 상태.
    private static func schedule(status: BriefingStatus, now: Date, timeZone: TimeZone) -> TranscriptFooter {
        guard case .on(let settings) = status else {
            return TranscriptFooter(title: BriefingCopy.offTitle)
        }
        let schedule = Schedule(settings: settings, now: now, timeZone: timeZone)
        let watcher = BriefingCopy.watcher(
            runner: settings.realtime.runner,
            model: settings.realtime.model[settings.realtime.runner],
            enabled: settings.realtime.enabled
        )
        let isWorkTime = settings.workHours.isWorkTime(now, in: timeZone)
        if isWorkTime, let nextFull = schedule.nextFullRunToday {
            return TranscriptFooter(
                title: BriefingCopy.nextFull(BriefingFormat.time(nextFull, in: timeZone)),
                detail: watcher,
                button: .briefNow(enabled: true)
            )
        }
        return TranscriptFooter(
            title: schedule.nextStartText.map(BriefingCopy.nextBriefing) ?? BriefingCopy.offTitle,
            detail: isWorkTime ? watcher : BriefingCopy.outsideWorkHours,
            button: .briefNow(enabled: true)
        )
    }
}

/// 날짜 줄: 보고 있는 날짜와 화살표로 갈 날짜.
struct DateBar: Equatable {
    var title: String
    var previous: LocalDay?
    var next: LocalDay?

    /// 화살표는 파일이 있는 날짜와 오늘 사이를 오간다.
    static func make(shown: LocalDay, available: [LocalDay], today: LocalDay) -> DateBar {
        let days = Set(available + [today]).filter { $0 <= today }.sorted()
        return DateBar(
            title: BriefingFormat.shortDay(shown),
            previous: days.last { $0 < shown },
            next: days.first { $0 > shown }
        )
    }
}

// MARK: - 내부

/// 대화 화면 하나의 모든 카드가 공유하는 값으로 카드와 원문 링크를 만든다.
private struct CardBuilder {
    let ledger: ActionLedger
    let shownDay: LocalDay
    let isToday: Bool
    let webBase: URL?
    let now: Date
    let timeZone: TimeZone

    func card(_ todo: Todo, in scope: String, badge: TodoCard.Badge?, compact: Bool) -> TodoCard {
        let state = ledger.state(of: todo.refs)
        // 기한 지남은 답이 정한 `dueAt`으로만 판단한다. 적힌 기한(`due`)은 글로만 보여 준다.
        let isOverdue = state == .open && todo.dueAt.map { $0 <= now } == true
        let hasDue = todo.due != nil || todo.dueAt != nil

        let bar: TodoCard.Bar = switch state {
        case .open: isOverdue ? .overdue : (hasDue ? .due : .none)
        default: .none
        }
        let stateText: String? = switch state {
        case .open: nil
        case .done(let at): BriefingCopy.doneState(time: BriefingFormat.time(at, in: timeZone))
        case .notTodo: nil
        }

        return TodoCard(
            id: "\(scope)/\(todo.id)",
            ref: todo.id,
            sources: TranscriptModel.sources(todo.refs),
            title: todo.title,
            due: todo.due.map { dueText($0, overdue: isOverdue ? todo.dueAt : nil) },
            nextAction: todo.nextAction,
            origin: "\(todo.place) · \(BriefingFormat.time(todo.receivedAt, on: shownDay, in: timeZone))",
            links: links(todo.refs),
            state: state,
            stateText: stateText,
            bar: bar,
            badge: badge,
            isCompact: compact,
            isActionable: isToday
        )
    }

    /// 적힌 기한 뒤에 `까지`를 붙인다. 기한이 지났으면 `deadline`부터 지난 시간을 덧붙인다:
    /// `12/3(목) 14:00까지 · 1시간 지남`.
    private func dueText(_ due: String, overdue deadline: Date?) -> String {
        let text = BriefingCopy.due(due)
        guard let deadline else { return text }
        return BriefingCopy.overdue(text, elapsed: BriefingFormat.elapsed(now.timeIntervalSince(deadline)))
    }

    /// 처리한 일과 대화 요약을 누르면 여는 원문. 참조 중 링크가 있는 첫 것이다.
    func firstLink(_ refs: [ItemRef]) -> URL? {
        urls(refs).first
    }

    /// 참조 순서대로 만든 원문 링크(`SourceLinks`). 같은 주소는 한 번만 둔다. 메일은 링크가 없다.
    private func links(_ refs: [ItemRef]) -> [TodoCard.SourceLink] {
        let urls = urls(refs)
        if urls.isEmpty { return [] }
        if urls.count == 1 {
            return [TodoCard.SourceLink(label: BriefingCopy.original, url: urls[0])]
        }
        return urls.enumerated().map { TodoCard.SourceLink(label: BriefingCopy.original($0.offset + 1), url: $0.element) }
    }

    private func urls(_ refs: [ItemRef]) -> [URL] {
        var urls: [URL] = []
        for ref in refs {
            guard let url = SourceLinks.url(for: ref, doorayWeb: webBase), !urls.contains(url) else { continue }
            urls.append(url)
        }
        return urls
    }
}

/// 업무 시간으로 계산한 다음 실행 시각.
private struct Schedule {
    let settings: BriefingSettings
    let now: Date
    let timeZone: TimeZone

    /// 오늘 남은 다음 전체 브리핑. 남은 것이 없으면 nil.
    var nextFullRunToday: Date? {
        let today = LocalDay(containing: now, in: timeZone)
        return settings.workHours.fullRunTimes(on: today.weekday, every: settings.fullIntervalHours)
            .map { today.date(at: $0, in: timeZone) }
            .first { $0 > now }
    }

    /// `내일 09:30`, `월요일 09:30`: 지금 이후 다음 업무 시작.
    var nextStartText: String? {
        let today = LocalDay(containing: now, in: timeZone)
        for ahead in 0...7 {
            let day = today.adding(days: ahead)
            guard let window = settings.workHours.window(on: day, in: timeZone), window.lowerBound > now else { continue }
            let name = ahead <= 1 ? BriefingFormat.relativeDay(day, today: today) : BriefingFormat.weekdayName(day)
            return "\(name) \(BriefingFormat.time(window.lowerBound, in: timeZone))"
        }
        return nil
    }
}

private extension Source {
    /// 대화 요약은 방부터, 그다음 프로젝트, 메일, Slack 순서로 읽는다.
    static let digestOrder: [Source] = [.chat, .task, .mail, .slack]
    /// 확인 범위와 '확인 못 함' 칩은 업무, 메신저, 메일, Slack 순서로 쓴다(와이어프레임 07-2~07-5).
    static let coverageOrder: [Source] = [.task, .chat, .mail, .slack]
}
