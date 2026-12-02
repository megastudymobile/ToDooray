// Author: JunyoungJung · 2026-12-02
import Briefing
import Foundation

// 브리핑 창에 보이는 모든 것은 저장된 기록과 시각으로 여기서 계산한다. 뷰는 이 값을 배치만 하고,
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
    /// 사용자가 펼친 이전 전체 브리핑. 가장 최근 전체 브리핑은 늘 펼쳐 둔다.
    var expandedFull: Set<UUID> = []
    /// 이 시각 뒤에 만든 브리핑은 사용자에게 새 브리핑이다. nil이면 표시를 그리지 않는다.
    var seenUntil: Date?
}

// MARK: - 줄

/// 대화 화면의 줄이나 버블 하나. 위에서 아래 순서.
enum TranscriptRow: Equatable, Identifiable {
    /// `오늘 · 12월 2일 수요일`
    case dayHeader(String)
    /// 보고 있는 날짜의 전날. 누르면 그 날짜로 가는 한 줄로 접는다.
    case previousDay(PreviousDay)
    /// 전날 아직 미처리인 할 일. 맨 위에 한 번 보여 준다.
    case carriedOver(CarriedOver)
    /// 그날 가장 최근 것보다 이전의 전체 브리핑.
    case collapsedFull(CollapsedFull)
    case realtime(RealtimeBubble)
    case full(FullBubble)
    /// 내가 누른 행동. 보낸 메시지처럼 오른쪽에 둔다.
    case action(ActionBubble)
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
        case .collapsedFull: "collapsedFull"
        case .realtime: "realtime"
        case .full: "full"
        case .action: "action"
        case .newMarker: "newMarker"
        case .quietRun: "quietRun"
        case .workEnded: "workEnded"
        case .empty: "empty"
        }
    }

    var id: String {
        switch self {
        case .dayHeader: "dayHeader"
        case .previousDay: "previousDay"
        case .carriedOver: "carriedOver"
        case .collapsedFull(let row): "briefing-\(row.id)"
        case .realtime(let bubble): "briefing-\(bubble.id)"
        case .full(let bubble): "briefing-\(bubble.id)"
        case .action(let bubble): "action-\(bubble.index)"
        case .newMarker: "newMarker"
        case .quietRun(let text): "quiet-\(text)"
        case .workEnded: "workEnded"
        case .empty: "empty"
        }
    }

    /// 줄 안의 카드. 보이는 순서.
    var cards: [TodoCard] {
        switch self {
        case .carriedOver(let group): group.cards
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
}

struct CarriedOver: Equatable {
    /// `브리핑 · 어제에서 넘어온 미처리 1건`
    var label: String
    var cards: [TodoCard]
}

struct CollapsedFull: Equatable {
    var id: UUID
    /// `오늘 전체 브리핑 · 09:30`
    var title: String
    /// `미처리 1 · 처리 0`
    var summary: String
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
        var sources: [String]
        var text: String
    }

    struct DigestGroup: Equatable {
        var source: String
        /// 굵은 장소 이름 뒤에 요약.
        var lines: [(place: String, text: String)]

        static func == (lhs: DigestGroup, rhs: DigestGroup) -> Bool {
            lhs.source == rhs.source && lhs.lines.elementsEqual(rhs.lines) { $0.place == $1.place && $0.text == $1.text }
        }
    }

    var id: UUID
    /// `브리핑 · 오늘 전체 · 15:30`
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
    var digests: [DigestGroup]
    /// 실행이 읽은 범위, 그다음 읽지 못한 범위.
    var coverage: [String]
    /// 사용자가 펼친 이전 전체 브리핑이면 true. 다시 접을 수 있다.
    var canCollapse: Bool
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
    /// `업무`, `메신저`. 참조 순서대로 출처마다 하나.
    var sources: [String]
    var title: String
    /// `12/3(목)까지`, `오늘 16:00까지 · 1시간 지남`. 적힌 기한이 없으면 nil.
    var due: String?
    var nextAction: String
    /// `예시-프로젝트/12 · 14:02`
    var origin: String
    var links: [SourceLink]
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

/// 할 일의 기한. `due`는 원문에 기한이 있을 때만 적힌다. 앱은 `YYYY-MM-DD`와 ISO 8601 일시를 읽고,
/// 그 밖의 글은 적힌 그대로 보여 주며 기한 지남으로 보지 않는다.
enum DueDate: Equatable {
    case deadline(Date, hasTime: Bool)
    case text(String)

    static func parse(_ text: String, in timeZone: TimeZone) -> DueDate {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if let day = LocalDay(trimmed) {
            // 그날 하루 전체가 기한이다. 다음 날 0시부터 기한 지남.
            return .deadline(day.adding(days: 1).date(at: midnight, in: timeZone), hasTime: false)
        }
        if let date = try? Date.ISO8601FormatStyle().parse(trimmed) {
            return .deadline(date, hasTime: true)
        }
        return .text(trimmed)
    }

    private static let midnight = ClockTime(hour: 0, minute: 0)!
}

// MARK: - 모델

enum TranscriptModel {
    /// 하루치 줄을 만든다.
    ///
    /// - `record`: 보고 있는 날짜의 파일.
    /// - `carryover`: 기록이 있는 전날. 없으면 nil.
    /// - `webBase`: 업무 링크에 쓰는 Dooray 테넌트 주소. 설정 전에는 nil.
    static func make(
        record: DayRecord,
        carryover: Carryover?,
        options: TranscriptOptions = TranscriptOptions(),
        status: BriefingStatus = .off,
        webBase: URL?,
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
            rows.append(.previousDay(PreviousDay(
                day: carryover.day,
                title: BriefingFormat.dayHeader(carryover.day, today: today),
                summary: BriefingCopy.previousDaySummary(briefings: carryover.briefingCount, open: carryover.openTodos.count)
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
            now: now,
            timeZone: timeZone
        )

        if let empty = emptyState(record: record, rows: rows, carryover: carryover, options: options, status: status, today: today, now: now, timeZone: timeZone) {
            rows.append(.empty(empty))
        }
        return rows
    }

    /// 날짜 파일에 있는 줄을 시간 순서로 만든다: 브리핑, 내 행동, 새 브리핑 표시, 업무 시간 종료.
    private static func events(
        record: DayRecord,
        builder: CardBuilder,
        carryover: Carryover?,
        options: TranscriptOptions,
        status: BriefingStatus,
        now: Date,
        timeZone: TimeZone
    ) -> [TranscriptRow] {
        let openOnly = options.filter == .openOnly
        let briefings = record.briefings.enumerated()
            .sorted { ($0.element.createdAt, $0.offset) < ($1.element.createdAt, $1.offset) }
            .map(\.element)
        let newestFull = briefings.last { $0.kind == .full }?.id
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
                isNewestFull: briefing.id == newestFull,
                options: options,
                timeZone: timeZone
            )
            if let row {
                timed.append((briefing.createdAt, offset * 2 + 1, row))
            }
            reportedSoFar.formUnion(briefing.todos.flatMap(\.refs))
        }

        if !openOnly {
            let base = briefings.count * 2
            for (index, action) in record.actions.enumerated() {
                let title = titles[action.ref] ?? action.ref.description
                timed.append((action.at, base + index, .action(ActionBubble(
                    index: index,
                    text: BriefingCopy.userAction(action.kind, title: title),
                    time: BriefingFormat.time(action.at, in: timeZone)
                ))))
            }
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
        isNewestFull: Bool,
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
            guard isNewestFull || options.expandedFull.contains(briefing.id) else {
                return .collapsedFull(CollapsedFull(
                    id: briefing.id,
                    title: BriefingCopy.collapsedFull(time: time),
                    summary: BriefingCopy.collapsedSummary(open: openCount, handled: briefing.handled.count)
                ))
            }
            // 기한 지난 것을 먼저, 나머지는 실행이 정한 순서대로.
            let ordered = allCards.filter { $0.isOverdue && $0.isOpen } + allCards.filter { !($0.isOverdue && $0.isOpen) }
            let cards = ordered.filter { !openOnly || $0.isOpen }
            let showHandled = !openOnly && !briefing.handled.isEmpty
            return .full(FullBubble(
                id: briefing.id,
                label: BriefingCopy.label(.full, time: time),
                headline: BriefingCopy.fullHeadline("\(BriefingFormat.shortDay(LocalDay(containing: briefing.createdAt, in: timeZone))) \(time)"),
                chips: chips(briefing, openCount: openCount),
                todosTitle: BriefingCopy.openTodos(openCount),
                cards: cards,
                handledTitle: showHandled ? BriefingCopy.handledItems(briefing.handled.count) : nil,
                handled: showHandled ? briefing.handled.map(handledLine) : [],
                digestSummary: digestSummary(briefing.digests),
                digests: digestGroups(briefing.digests),
                coverage: coverageLines(briefing.coverage),
                canCollapse: !isNewestFull
            ))
        }
    }

    // MARK: 전체 브리핑 구성

    private static func chips(_ briefing: Briefing, openCount: Int) -> [FullBubble.Chip] {
        var chips = [
            FullBubble.Chip(text: BriefingCopy.openChip(openCount), style: .strong),
            FullBubble.Chip(text: BriefingCopy.handledChip(briefing.handled.count), style: .plain),
        ]
        let unavailable = Source.allCases.filter { briefing.coverage.unavailable[$0] != nil }
        if !unavailable.isEmpty {
            let names = unavailable.map(BriefingCopy.sourceName).joined(separator: ", ")
            chips.append(FullBubble.Chip(text: BriefingCopy.unavailableChip(names), style: .dashed))
        }
        return chips
    }

    private static func handledLine(_ handled: Handled) -> FullBubble.HandledLine {
        FullBubble.HandledLine(
            sources: sourceNames(handled.refs),
            text: BriefingCopy.handledLine(summary: handled.summary, evidence: handled.evidence, place: handled.place)
        )
    }

    private static func digestSummary(_ digests: [Digest]) -> String? {
        guard !digests.isEmpty else { return nil }
        return Source.digestOrder.compactMap { source in
            let count = digests.count { $0.source == source }
            return count > 0 ? BriefingCopy.digestCount(source, count) : nil
        }
        .joined(separator: " · ")
    }

    private static func digestGroups(_ digests: [Digest]) -> [FullBubble.DigestGroup] {
        Source.digestOrder.compactMap { source in
            let lines = digests.filter { $0.source == source }.map { (place: $0.place, text: $0.text) }
            return lines.isEmpty ? nil : FullBubble.DigestGroup(source: BriefingCopy.sourceName(source), lines: lines)
        }
    }

    private static func coverageLines(_ coverage: Coverage) -> [String] {
        let checked = Source.allCases.compactMap { source in
            coverage.checked[source].map { BriefingCopy.checked(source, $0) }
        }
        var lines = [checked.isEmpty ? BriefingCopy.nothingChecked : checked.joined(separator: " · ")]
        for source in Source.allCases {
            if let reason = coverage.unavailable[source] {
                lines.append(BriefingCopy.unavailable(source, reason: reason))
            }
        }
        lines += coverage.partial.map(BriefingCopy.partial)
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

    static func sourceNames(_ refs: [ItemRef]) -> [String] {
        var names: [String] = []
        for ref in refs {
            let name = BriefingCopy.sourceName(ref.source)
            if !names.contains(name) { names.append(name) }
        }
        return names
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
                    EmptyState.Button(title: BriefingCopy.briefNow, action: .briefNow, isEnabled: false),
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

/// 대화 화면 아래 줄. 실행 기능이 들어오기 전까지 "지금 브리핑"은 꺼 둔다.
struct TranscriptFooter: Equatable {
    var title: String
    var detail: String?
    var canBriefNow = false

    static func make(status: BriefingStatus, now: Date, timeZone: TimeZone) -> TranscriptFooter {
        guard case .on(let settings) = status else {
            return TranscriptFooter(title: BriefingCopy.offTitle)
        }
        let schedule = Schedule(settings: settings, now: now, timeZone: timeZone)
        let watcher = BriefingCopy.watcher(
            runner: settings.realtime.runner,
            model: settings.realtime.model[settings.realtime.runner],
            enabled: settings.realtime.enabled
        )
        if settings.workHours.isWorkTime(now, in: timeZone), let nextFull = schedule.nextFullRunToday {
            return TranscriptFooter(title: BriefingCopy.nextFull(BriefingFormat.time(nextFull, in: timeZone)), detail: watcher)
        }
        return TranscriptFooter(
            title: schedule.nextStartText.map(BriefingCopy.nextBriefing) ?? BriefingCopy.offTitle,
            detail: settings.workHours.isWorkTime(now, in: timeZone) ? watcher : BriefingCopy.outsideWorkHours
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

/// 대화 화면 하나의 모든 카드가 공유하는 값으로 카드를 만든다.
private struct CardBuilder {
    let ledger: ActionLedger
    let shownDay: LocalDay
    let isToday: Bool
    let webBase: URL?
    let now: Date
    let timeZone: TimeZone

    func card(_ todo: Todo, in scope: String, badge: TodoCard.Badge?, compact: Bool) -> TodoCard {
        let state = ledger.state(of: todo.refs)
        let due = todo.due.map { DueDate.parse($0, in: timeZone) }
        let isOverdue = if case .deadline(let deadline, _) = due { deadline <= now } else { false }

        let bar: TodoCard.Bar = switch (state, due) {
        case (.open, nil): .none
        case (.open, _): isOverdue ? .overdue : .due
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
            sources: TranscriptModel.sourceNames(todo.refs),
            title: todo.title,
            due: due.map { dueText($0, overdue: isOverdue && state == .open) },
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

    private func dueText(_ due: DueDate, overdue: Bool) -> String {
        switch due {
        case .text(let text):
            return BriefingCopy.due(text)
        case .deadline(let deadline, let hasTime):
            let today = LocalDay(containing: now, in: timeZone)
            // 날짜만 있는 기한은 다음 날 0시이므로, 마감되는 그날의 이름을 쓴다.
            let day = LocalDay(containing: hasTime ? deadline : deadline.addingTimeInterval(-1), in: timeZone)
            // 기존 브리핑처럼 오늘만 상대적으로 부른다: `오늘 16:00까지`, `12/3(목)까지`.
            var when = day == today ? BriefingCopy.today : BriefingFormat.shortDay(day)
            if hasTime { when += " \(BriefingFormat.time(deadline, in: timeZone))" }
            let text = BriefingCopy.due(when)
            return overdue ? BriefingCopy.overdue(text, elapsed: BriefingFormat.elapsed(now.timeIntervalSince(deadline))) : text
        }
    }

    /// ID로 만드는 Dooray 업무 링크. 참조에 프로젝트 ID가 없으므로 테넌트의 프로젝트 없는 업무
    /// 주소(`/project/tasks/<업무ID>`)를 쓴다. 메신저, 메일, Slack은 아직 링크가 없다.
    private func links(_ refs: [ItemRef]) -> [TodoCard.SourceLink] {
        guard let webBase else { return [] }
        var urls: [URL] = []
        for ref in refs {
            let postID: String
            switch ref {
            case .task(let id), .comment(let id, _): postID = id
            case .chat, .mail, .slack: continue
            }
            let url = webBase.appending(path: "project/tasks/\(postID)")
            if !urls.contains(url) { urls.append(url) }
        }
        if urls.count == 1 {
            return [TodoCard.SourceLink(label: BriefingCopy.original, url: urls[0])]
        }
        return urls.enumerated().map { TodoCard.SourceLink(label: BriefingCopy.original($0.offset + 1), url: $0.element) }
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
}
