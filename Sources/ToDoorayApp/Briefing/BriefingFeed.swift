// Author: JunyoungJung · 2026-12-02
import Briefing
import Foundation
import Observation

/// 패널의 브리핑 탭이 보여 주는 것: 보고 있는 날짜의 파일, 전날의 미처리 할 일, 탭 자체의 선택. 보고 있는
/// 날짜, 그 전에 파일이 있는 날짜 하나, 날짜 이름 목록만 읽는다. 카드를 처리하면 오늘 파일에
/// `UserAction`을 덧붙일 뿐 앱 밖에는 아무것도 바꾸지 않는다.
@MainActor
@Observable
final class BriefingFeed {
    private(set) var shownDay: LocalDay
    private(set) var record: DayRecord
    private(set) var carryover: Carryover?
    /// 그 전에 파일이 있는 날짜. 맨 위 전날 줄을 펼칠 때 그날의 줄을 만든다.
    private(set) var previous: EarlierDay?
    private(set) var availableDays: [LocalDay] = []
    /// 보고 있는 날짜를 읽지 못한 이유. 읽었으면 nil.
    private(set) var loadError: String?
    var options = TranscriptOptions()
    var status: BriefingStatus = .off
    /// 탭이 스크롤해 보여 줄 브리핑. 알림을 눌러 열 때만 있고, 다른 날짜로 가면 지운다.
    private(set) var focus: BriefingFocus?
    @ObservationIgnored private var focusSerial = 0
    /// "할 일 아님"을 누른 뒤의 판단 규칙 제안. 탭에만 있고, "이번만"을 누르거나 그 행동을 되돌리면 사라진다.
    private(set) var suggestion: RuleSuggestion?
    /// 확인 요청 버블에서 저장하지 못한 이유.
    private(set) var questionErrors: [MemoryTopic: String] = [:]

    @ObservationIgnored let store: BriefingStore
    /// 확인 요청 버블과 판단 규칙 저장이 쓰는 메모리. 메모리 창과 같은 것이다.
    @ObservationIgnored let memory: MemoryFeed
    @ObservationIgnored private let model: AppModel
    @ObservationIgnored private let timeZone: TimeZone

    init(store: BriefingStore, memory: MemoryFeed, model: AppModel, timeZone: TimeZone = .current) {
        self.store = store
        self.memory = memory
        self.model = model
        self.timeZone = timeZone
        let today = LocalDay(containing: model.now, in: timeZone)
        shownDay = today
        record = DayRecord(day: today)
    }

    var today: LocalDay { LocalDay(containing: model.now, in: timeZone) }

    var rows: [TranscriptRow] {
        if loadError != nil {
            return [
                .dayHeader(BriefingFormat.dayHeader(shownDay, today: today)),
                .empty(EmptyState(kind: .loadFailed, title: BriefingCopy.loadFailedTitle, message: loadError)),
            ]
        }
        let rows = TranscriptModel.make(
            record: record,
            carryover: carryover,
            previous: previous,
            options: options,
            status: status,
            webBase: model.settings.webBase,
            memory: memory.memory,
            suggestion: suggestion,
            progress: model.briefingMonitor.progress,
            now: model.now,
            timeZone: timeZone
        )
        guard !questionErrors.isEmpty else { return rows }
        return rows.map { row in
            guard case .question(var bubble) = row else { return row }
            bubble.error = questionErrors[bubble.topic]
            return .question(bubble)
        }
    }

    var dateBar: DateBar {
        DateBar.make(shown: shownDay, available: availableDays, today: today)
    }

    var footer: TranscriptFooter {
        footer(at: model.now)
    }

    /// 확인하는 중의 경과 시간처럼 매초 바뀌는 아래 줄. 앱 시계로 계산하므로 디버그 실행에서 시계를
    /// 멈추면 경과 시간도 멈춘다.
    var tickingFooter: TranscriptFooter {
        footer(at: model.currentTime)
    }

    private func footer(at now: Date) -> TranscriptFooter {
        TranscriptFooter.make(
            status: status, state: model.briefingState, progress: model.briefingMonitor.progress, now: now, timeZone: timeZone
        )
    }

    /// `day`와 그 전에 파일이 있는 날짜 둘을 읽는다. 둘째 것은 전날을 펼칠 때 카드 표시에 쓴다. 읽지 못한 날짜는 빈 화면 대신 이유를 보여 준다.
    /// `focus`를 주면 그 브리핑으로 스크롤한다. 같은 브리핑을 다시 줘도 다시 스크롤한다.
    func show(_ day: LocalDay, focus briefingID: UUID? = nil) async {
        let previousDay = shownDay
        defer {
            if let briefingID {
                focusSerial += 1
                focus = BriefingFocus(rowID: TranscriptRow.briefingRowID(briefingID), serial: focusSerial)
            } else if day != previousDay {
                focus = nil
            }
        }
        let days: [LocalDay]
        do throws(BriefingStoreError) {
            days = try await store.availableDays()
        } catch {
            fail(day, error)
            return
        }
        availableDays = days
        do throws(BriefingStoreError) {
            let shown = try await store.record(for: day)
            let previous = try await earlierDay(before: day, in: days)
            if day != shownDay {
                options.expandedFull = []
                options.previousDayOpen = false
            }
            shownDay = day
            record = shown
            self.previous = previous
            self.carryover = previous.map { Carryover(previous: $0.record) }
            loadError = nil
        } catch {
            fail(day, error)
        }
    }

    /// `day` 전에 파일이 있는 날짜와, 그보다 또 앞선 날짜에서 넘어온 것.
    private func earlierDay(before day: LocalDay, in days: [LocalDay]) async throws(BriefingStoreError) -> EarlierDay? {
        guard let previousDay = days.last(where: { $0 < day }) else { return nil }
        let record = try await store.record(for: previousDay)
        let carryover: Carryover? = if let dayBefore = days.last(where: { $0 < previousDay }) {
            Carryover(previous: try await store.record(for: dayBefore))
        } else {
            nil
        }
        return EarlierDay(record: record, carryover: carryover)
    }

    func reload() async {
        await show(shownDay)
        await memory.reload()
    }

    /// 현재 시각으로 행동을 덧붙이고, 보고 있는 날짜를 다시 읽는다. "할 일 아님"이면 그 카드로 판단 규칙
    /// 문장을 만들어 제안한다. 되돌리면 제안을 거둔다.
    func act(_ kind: UserAction.Kind) async throws(BriefingStoreError) {
        let now = model.now
        try await store.append(UserAction(kind, at: now))
        switch kind {
        case .notTodo(let ref):
            suggestion = RuleSuggestion(ref: ref, title: title(of: ref) ?? ref.description, at: now)
            // 제안은 대화 맨 아래에 생기므로, 누른 카드가 위에 있어도 보이게 그 버블로 스크롤한다.
            focusSerial += 1
            focus = BriefingFocus(rowID: "ruleSuggestion", serial: focusSerial)
        case .undo(let ref) where suggestion?.ref == ref && suggestion?.savedNumber == nil:
            suggestion = nil
        case .done, .undo:
            break
        }
        await reload()
    }

    /// 확인 요청 버블의 "저장". 답은 직접 입력으로 남고, 다 채워지면 버블이 사라진다.
    func answer(_ topic: MemoryTopic, _ values: [MemoryField: String]) async {
        do throws(MemoryError) {
            try await memory.answer(topic, values)
            questionErrors[topic] = nil
        } catch {
            questionErrors[topic] = error.message
        }
    }

    /// 확인 요청 버블의 "묻지 않기".
    func mute(_ topic: MemoryTopic) async {
        do throws(MemoryError) {
            try await memory.mute(topic)
            questionErrors[topic] = nil
        } catch {
            questionErrors[topic] = error.message
        }
    }

    /// 판단 규칙 제안의 문장을 고친다.
    func editSuggestion(_ text: String) {
        suggestion?.text = text
        suggestion?.error = nil
    }

    /// 제안한 문장을 직접 입력한 판단 규칙으로 저장한다.
    func saveSuggestion() async {
        guard let text = suggestion?.text else { return }
        do throws(MemoryError) {
            let number = try await memory.addRule(text)
            suggestion?.savedNumber = number
            suggestion?.error = nil
        } catch {
            suggestion?.error = error.message
        }
    }

    /// "이번만": 저장하지 않고 제안을 거둔다.
    func dismissSuggestion() {
        suggestion = nil
    }

    /// 그 참조를 가진 가장 최근 할 일의 제목.
    private func title(of ref: ItemRef) -> String? {
        let todos = (carryover?.openTodos ?? []) + record.briefings.sorted { $0.createdAt < $1.createdAt }.flatMap(\.todos)
        return todos.last { $0.refs.contains(ref) }?.title
    }

    /// 맨 위 전날 줄을 그 자리에서 접거나 펼친다. 보고 있는 날짜는 바꾸지 않으므로 탭이 스크롤하지 않는다.
    func togglePreviousDay() {
        options.previousDayOpen.toggle()
    }

    /// 이전 전체 브리핑을 접거나 펼친다. 펼친 전날 안의 것도 같다.
    func toggleFull(_ id: UUID) {
        if options.expandedFull.contains(id) {
            options.expandedFull.remove(id)
        } else {
            options.expandedFull.insert(id)
        }
    }

    /// 브리핑 탭을 떠나거나 패널을 닫을 때 부른다. 지금 화면에 있는 것은 다음에 본 것으로 친다.
    func markSeen() {
        options.seenUntil = model.now
    }

    /// 브리핑 탭을 열 때 부른다. 메뉴바의 "새 요청" 표시와 미확인 브리핑 수를 지운다.
    func opened() {
        model.handleBriefing(.unreadSeen)
    }

    private func fail(_ day: LocalDay, _ error: BriefingStoreError) {
        shownDay = day
        record = DayRecord(day: day)
        carryover = nil
        previous = nil
        loadError = Self.describe(error)
    }

    static func describe(_ error: BriefingStoreError) -> String {
        switch error {
        case .corrupt(let day, _): "\(day) 기록 파일의 형식이 맞지 않습니다. 파일은 그대로 두었습니다."
        case .invalidRecord: "기록을 저장하지 못했습니다."
        case .fileSystem(let path, let detail): "\(path): \(detail)"
        }
    }
}

/// 탭이 스크롤할 줄. `serial`이 바뀌면 같은 줄이라도 다시 스크롤한다.
struct BriefingFocus: Equatable {
    var rowID: String
    var serial: Int
}
