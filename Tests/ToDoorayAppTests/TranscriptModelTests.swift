// Author: JunyoungJung · 2026-12-02
import Briefing
import Foundation
import Testing
@testable import ToDoorayApp

private let seoulZone = TimeZone(identifier: "Asia/Seoul")!
private let webBase = URL(string: "https://example.dooray.com")!

private func record(_ name: String) throws -> DayRecord {
    let url = URL(filePath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appending(path: "fixtures/briefing/\(name).json")
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return try decoder.decode(DayRecord.self, from: Data(contentsOf: url))
}

private func rows(
    _ day: DayRecord,
    previous: DayRecord? = nil,
    options: TranscriptOptions = TranscriptOptions(),
    status: BriefingStatus = .off,
    now: String
) -> [TranscriptRow] {
    TranscriptModel.make(
        record: day,
        carryover: previous.map(Carryover.init(previous:)),
        previous: previous.map { EarlierDay(record: $0, carryover: nil) },
        options: options,
        status: status,
        webBase: webBase,
        now: at(now),
        timeZone: seoulZone
    )
}

private func ref(_ text: String) -> ItemRef { ItemRef(text)! }

private extension [TranscriptRow] {
    var kinds: [String] { map(\.kind) }

    /// 펼쳐 보이는 전체 브리핑. 펼친 이전 전체 브리핑은 접는 줄 아래의 것을 센다.
    var fullBubbles: [FullBubble] {
        compactMap { row in
            switch row {
            case .full(let bubble): bubble
            case .earlierFull(let full): full.body
            default: nil
            }
        }
    }

    var actionTexts: [String] {
        compactMap { if case .action(let bubble) = $0 { bubble.text } else { nil } }
    }
}

@Suite struct TranscriptModelTests {
    /// 목요일 15:40. 두 번째 전체 브리핑 10분 뒤.
    static let fullDayNow = "2026-12-03T15:40:00+09:00"

    @Test func aFullBriefingDayReadsInTimeOrder() throws {
        let rows = rows(try record("day-full"), previous: try record("day-basic"), now: Self.fullDayNow)
        #expect(rows.kinds == [
            "previousDay", "carriedOver", "dayHeader", "earlierFull",
            "realtime", "realtime", "action", "full", "action", "action",
        ])
        #expect(rows.actionTexts == ["할 일 아님 · 사내 설문 참여 안내", "처리함 · 배포 일정 회신", "되돌리기 · 배포 일정 회신"])
        #expect(rows[2] == .dayHeader("오늘 · 12월 3일 목요일"))
    }

    @Test func onlyTheNewestFullBriefingIsOpen() throws {
        let day = try record("day-full")
        let earlier = day.briefings[0].id
        let folded = rows(day, now: Self.fullDayNow)
        // 09:30의 할 일(task:12)은 15:30에도 있다.
        #expect(folded.contains(.earlierFull(EarlierFull(id: earlier, title: "전체 브리핑 · 09:30", summary: "15:30에 모두 있음"))))
        #expect(folded.fullBubbles.map(\.id) == [day.briefings[3].id])
        #expect(folded.fullBubbles.map(\.label) == ["브리핑 · 전체 · 15:30"])

        // 펼쳐도 접는 줄은 같은 자리에 그대로 있고, 그 아래에 브리핑이 온다.
        let opened = rows(day, options: TranscriptOptions(expandedFull: [earlier]), now: Self.fullDayNow)
        #expect(opened.kinds == folded.kinds)
        guard case .earlierFull(let line) = opened[1] else { Issue.record("no earlier full line"); return }
        #expect(line.isOpen)
        #expect(line.title == "전체 브리핑 · 09:30")
        #expect(opened.fullBubbles.map(\.id) == [earlier, day.briefings[3].id])
    }

    @Test func anEarlierFullBriefingSaysWhatTheNewestOneLacks() throws {
        var day = try record("day-full")
        let newest = day.briefings[3]
        // 15:30이 task:12를 다시 알리지 않았다면 09:30에만 있는 할 일이 하나다.
        day.briefings[3] = Briefing(
            id: newest.id,
            kind: newest.kind,
            createdAt: newest.createdAt,
            runner: newest.runner,
            todos: newest.todos.filter { !$0.refs.contains(ref("task:12")) },
            handled: newest.handled,
            digests: newest.digests,
            coverage: newest.coverage
        )
        guard case .earlierFull(let line) = rows(day, now: Self.fullDayNow)[1] else {
            Issue.record("no earlier full line"); return
        }
        #expect(line.summary == "15:30에 없는 할 일 1건")
    }

    @Test func thePreviousDayOpensInPlace() throws {
        let previous = try record("day-full")
        let today = DayRecord(day: LocalDay("2026-12-04")!)
        let now = "2026-12-04T10:00:00+09:00"

        let folded = rows(today, previous: previous, now: now)
        guard case .previousDay(let closed) = folded[0] else { Issue.record("no previous day line"); return }
        #expect(!closed.isOpen)

        // 날짜는 옮기지 않는다: 전날 줄은 맨 위에 그대로 있고, 오늘 줄도 그대로다.
        let opened = rows(today, previous: previous, options: TranscriptOptions(previousDayOpen: true), now: now)
        #expect(opened.kinds == folded.kinds)
        #expect(opened.map(\.id) == folded.map(\.id))
        guard case .previousDay(let open) = opened[0] else { Issue.record("no previous day line"); return }
        #expect(open.title == closed.title)
        let earlier = try #require(open.rows)
        // 그날의 줄을 날짜 머리 없이 같은 순서로 둔다. 그날의 이전 전체 브리핑은 접는 줄이다.
        #expect(earlier.kinds == ["earlierFull", "realtime", "realtime", "action", "full", "action", "action"])
        // 지난 날짜처럼 읽기 전용이다.
        #expect(earlier.flatMap(\.cards).allSatisfy { !$0.isActionable })
        // 펼친 전날의 카드는 오늘 화면의 카드로 세지 않는다.
        #expect(opened.flatMap(\.cards) == folded.flatMap(\.cards))
    }

    @Test func anEarlierFullBriefingOpensInsideThePreviousDay() throws {
        let previous = try record("day-full")
        let options = TranscriptOptions(expandedFull: [previous.briefings[0].id], previousDayOpen: true)
        let opened = rows(DayRecord(day: LocalDay("2026-12-04")!), previous: previous, options: options, now: "2026-12-04T10:00:00+09:00")
        guard case .previousDay(let day) = opened[0], case .earlierFull(let line)? = day.rows?.first else {
            Issue.record("no earlier full line in the previous day"); return
        }
        #expect(line.body?.id == previous.briefings[0].id)
        #expect(line.body?.headline == "12/3(목) 09:30 기준")
    }

    @Test func theOpenedPreviousDayMatchesVisitingThatDay() throws {
        let previous = try record("day-full")
        let dayBefore = try record("day-basic")
        let now = at("2026-12-04T10:00:00+09:00")
        // 날짜 줄로 12/3에 가서 보는 화면.
        let visited = TranscriptModel.make(
            record: previous, carryover: Carryover(previous: dayBefore), webBase: webBase, now: now, timeZone: seoulZone
        )
        // 12/4에서 전날 줄을 펼친 화면.
        let opened = TranscriptModel.make(
            record: DayRecord(day: LocalDay("2026-12-04")!),
            carryover: Carryover(previous: previous),
            previous: EarlierDay(record: previous, carryover: Carryover(previous: dayBefore)),
            options: TranscriptOptions(previousDayOpen: true),
            webBase: webBase,
            now: now,
            timeZone: seoulZone
        )
        guard case .previousDay(let line) = opened.first else { Issue.record("no previous day line"); return }
        // 날짜 머리와 그 위(전날 줄, 넘어온 미처리)를 뺀 나머지가 같다. '이전에 알림' 표시도 같다.
        let visitedEvents = Array(visited.drop { $0.kind != "dayHeader" }.dropFirst())
        #expect(line.rows == visitedEvents)
    }

    @Test func aFullBriefingPutsOverdueCardsFirst() throws {
        let full = try #require(rows(try record("day-full"), previous: try record("day-basic"), now: Self.fullDayNow).fullBubbles.first)
        #expect(full.cards.map(\.title) == ["앱 버전 확인", "결제 오류 재현 결과 공유", "보안 교육 수료 여부 회신", "배포 일정 회신"])
        #expect(full.cards.map(\.bar) == [.overdue, .due, .due, .due])
        #expect(full.cards[0].due == "12/3(목) 14:00까지 · 1시간 지남")
        #expect(full.cards[1].due == "12/4(금)까지")
        // 오늘 앞서 또는 전날 알린 것, 아니면 이번 실행에서 새로 알린 것.
        #expect(full.cards.map(\.badge) == [.reportedBefore, .reportedBefore, .new, .new])
        #expect(full.chips.map(\.text) == ["미처리 4", "처리 1", "확인 못 함 · Slack"])
        #expect(full.todosTitle == "미처리 할 일 4건")
        #expect(full.headline == "12/3(목) 15:30 기준")
        #expect(full.handled.map(\.text) == ["테스트 계정 요청. 13:10에 계정을 답장함 (예시 팀 방)"])
        #expect(full.handled.map(\.sources) == [[.chat]])
        #expect(full.digestSummary == "방 1 · 프로젝트 1")
        #expect(full.digests.map(\.source) == [.chat, .task])
        // 확인 범위는 업무, 메신저, 메일, Slack 순서로 쓴다.
        #expect(full.coverage == ["업무 5건 · 메신저 12건 · 메일 4건", "확인 못 함: Slack. 인증이 필요합니다."])
    }

    @Test func yesterdaysRuleSuggestionDoesNotFollowTheWindowIntoToday() throws {
        // 12/3에 "할 일 아님"을 누르고 창을 연 채 12/4가 됐다. 그 행동이 없는 12/4 화면에 제안만 남지 않는다.
        let suggestion = RuleSuggestion(ref: ItemRef("task:12")!, title: "결제 오류 재현 결과 공유", at: at("2026-12-03T15:40:00+09:00"))
        func make(_ day: DayRecord, now: String) -> [TranscriptRow] {
            TranscriptModel.make(
                record: day, carryover: nil, webBase: nil, suggestion: suggestion,
                now: at(now), timeZone: seoulZone
            )
        }
        let sameDay = make(try record("day-full"), now: "2026-12-03T16:00:00+09:00")
        #expect(sameDay.contains { $0.kind == "ruleSuggestion" })
        let nextDay = make(DayRecord(day: LocalDay("2026-12-04")!), now: "2026-12-04T10:00:00+09:00")
        #expect(!nextDay.contains { $0.kind == "ruleSuggestion" })
    }

    @Test func coverageAndUnavailableChipFollowTheTaskChatMailSlackOrder() throws {
        let briefing = Briefing(
            kind: .full, createdAt: at("2026-12-03T09:30:00+09:00"), runner: .claude,
            todos: [],
            coverage: Coverage(
                checked: [.slack: 6, .chat: 9, .task: 4],
                unavailable: [.slack: "인증이 필요합니다", .mail: "계정이 없습니다"]
            )
        )
        let day = DayRecord(day: LocalDay("2026-12-03")!, briefings: [briefing])
        let full = try #require(rows(day, now: "2026-12-03T10:00:00+09:00").fullBubbles.first)
        #expect(full.coverage.prefix(3) == ["업무 4건 · 메신저 9건 · Slack 6건", "확인 못 함: 메일. 계정이 없습니다", "확인 못 함: Slack. 인증이 필요합니다"])
        #expect(full.chips.last?.text == "확인 못 함 · 메일, Slack")
    }

    @Test func aMergedCardLinksEachSourceAndItsTitleOpensTheFirst() throws {
        let full = try #require(rows(try record("day-full"), now: Self.fullDayNow).fullBubbles.first)
        let merged = try #require(full.cards.first { $0.title == "배포 일정 회신" })
        #expect(merged.sources == [.task, .chat])
        #expect(merged.ref == ref("task:15"))
        let task = URL(string: "https://example.dooray.com/project/tasks/15")!
        let room = URL(string: "https://example.dooray.com/messenger/channel/2001/log/3101")!
        #expect(merged.links == [TodoCard.SourceLink(label: "원문 1", url: task), TodoCard.SourceLink(label: "원문 2", url: room)])
        #expect(merged.titleLink == task)
        #expect(merged.origin == "예시-프로젝트/15 · 10:12")
    }

    @Test func slackOpensItsChannelAndMailHasNoLink() throws {
        let full = try #require(rows(try record("day-full"), now: Self.fullDayNow).fullBubbles.first)
        let slack = try #require(full.cards.first { $0.title == "앱 버전 확인" })
        #expect(slack.links == [TodoCard.SourceLink(label: "원문", url: URL(string: "https://slack.com/app_redirect?channel=CEXAMPLE")!)])
        let mail = try #require(full.cards.first { $0.title == "보안 교육 수료 여부 회신" })
        #expect(mail.links == [])
        #expect(mail.titleLink == nil)
    }

    @Test func aHandledLineAndADigestOpenTheirOriginal() throws {
        let full = try #require(rows(try record("day-full"), now: Self.fullDayNow).fullBubbles.last)
        #expect(full.handled.map(\.link) == [URL(string: "https://example.dooray.com/messenger/channel/2001/log/3050")])
        // 메신저 요약은 그 대화를 열고, 근거를 적지 않은 예전 요약은 링크가 없다.
        #expect(full.digests.map(\.link) == [URL(string: "https://example.dooray.com/messenger/channel/2001/log/3060"), nil])
    }

    @Test func withoutADoorayAddressOnlySlackHasALink() throws {
        let day = try record("day-full")
        let made = TranscriptModel.make(record: day, carryover: nil, webBase: nil, now: at(Self.fullDayNow), timeZone: seoulZone)
        let full = try #require(made.fullBubbles.first)
        #expect(full.cards.first { $0.title == "배포 일정 회신" }?.links == [])
        #expect(full.cards.first { $0.title == "앱 버전 확인" }?.links.count == 1)
    }

    @Test func undoCancelsTheLatestActionOnThatReference() throws {
        // fixture는 합친 카드를 메신저 참조로 처리했다가 되돌린다.
        let full = try #require(rows(try record("day-full"), now: Self.fullDayNow).fullBubbles.first)
        #expect(full.cards.first { $0.title == "배포 일정 회신" }?.state == .open)

        let a = ref("task:1")
        let b = ref("chat:1:2")
        let t = { (minute: Int) in at("2026-12-03T10:\(String(format: "%02d", minute)):00+09:00") }
        let ledger = ActionLedger([
            UserAction(.done(a), at: t(0)),
            UserAction(.notTodo(a), at: t(1)),
            UserAction(.undo(a), at: t(2)),
            UserAction(.notTodo(b), at: t(3)),
            UserAction(.undo(b), at: t(4)),
            UserAction(.undo(b), at: t(5)),
        ])
        #expect(ledger.state(of: [a]) == .done(at: t(0)))
        #expect(ledger.state(of: [b]) == .open)
        // 합친 항목의 어느 쪽을 처리해도 항목 전체가 처리된다.
        #expect(ledger.state(of: [b, a]) == .done(at: t(0)))
    }

    @Test func doneAndNotTodoCardsTurnGray() throws {
        let rows = rows(try record("day-full"), now: Self.fullDayNow)
        let survey = try #require(rows.flatMap(\.cards).first { $0.title == "사내 설문 참여 안내" })
        #expect(survey.state == .notTodo(at: at("2026-12-03T13:05:00+09:00")))
        #expect(survey.bar == .none)

        let basic = TranscriptModel.make(record: try record("day-basic"), carryover: nil, webBase: nil, now: at("2026-12-02T15:00:00+09:00"), timeZone: seoulZone)
        let done = try #require(basic.flatMap(\.cards).first { $0.title == "앱 버전 확인" })
        #expect(done.stateText == "처리함 · 11:42")
        #expect(done.isActionable)
    }

    @Test func aBriefingInTheMakingSitsAtTheBottomOfToday() throws {
        let now = at("2026-12-02T14:21:27+09:00")
        var progress = RunProgress.full(runner: .claude, readsMail: true, readsSlack: true, startedAt: at("2026-12-02T14:21:00+09:00"))
        progress.complete(.messenger, count: 48)
        progress.complete(.tasks, count: 6)
        progress.complete(.mail, count: 3)
        progress.apply(.readSlack)
        progress.apply(.readSlack)
        progress.apply(.readSlack)

        let today = TranscriptModel.make(
            record: try record("day-basic"), carryover: nil, webBase: nil, progress: progress, now: now, timeZone: seoulZone
        )
        guard case .progress(let bubble) = today.last else {
            Issue.record("만드는 중 메시지가 맨 아래에 없다: \(today.map(\.kind))")
            return
        }
        #expect(today.last?.id == TranscriptRow.progressRowID)
        #expect(bubble.label == "브리핑 · 전체 · 만드는 중")
        #expect(bubble.title == "오늘 전체 브리핑")
        #expect(bubble.detail == "4/5 단계")
        #expect(bubble.steps.map(\.name) == ["Dooray 메신저 조회", "Dooray 업무 조회", "메일 조회", "Claude가 Slack 조회 중…", "Claude가 분석"])
        #expect(bubble.steps.map(\.meta) == ["48건", "6건", "3건", "3번", nil])
        #expect(bubble.steps.map(\.state) == [.done, .done, .done, .now, .waiting])

        // 빈 오늘에는 빈 화면 안내 대신 만드는 중 메시지만 둔다.
        let empty = TranscriptModel.make(
            record: DayRecord(day: LocalDay("2026-12-02")!), carryover: nil, webBase: nil, progress: progress, now: now, timeZone: seoulZone
        )
        #expect(empty.map(\.kind) == ["dayHeader", "progress"])
        // 다른 날짜를 보고 있으면 두지 않는다.
        let yesterday = TranscriptModel.make(
            record: DayRecord(day: LocalDay("2026-12-01")!), carryover: nil, webBase: nil, progress: progress, now: now, timeZone: seoulZone
        )
        #expect(!yesterday.map(\.kind).contains("progress"))
    }

    @Test func aRealtimeRunNamesItsRequestStep() {
        let now = at("2026-12-02T14:21:10+09:00")
        let jev = RunProgress.realtime(requests: 2, runner: .codex, judgedByJev: true, readsSlack: false, startedAt: now)
        let rows = TranscriptModel.make(record: DayRecord(day: LocalDay("2026-12-02")!), carryover: nil, webBase: nil, progress: jev, now: now, timeZone: seoulZone)
        guard case .progress(let bubble) = rows.last else {
            Issue.record("만드는 중 메시지가 없다")
            return
        }
        #expect(bubble.label == "브리핑 · 실시간 · 만드는 중")
        #expect(bubble.title == "새 요청 2건")
        #expect(bubble.detail == "2/2 단계")
        #expect(bubble.steps.map(\.name) == ["Jev가 요청 판정", "Codex가 분석 중…"])
        #expect(bubble.steps.first?.meta == "2건")

        let rules = RunProgress.realtime(requests: 1, runner: .claude, judgedByJev: false, readsSlack: false, startedAt: now)
        let ruleRows = TranscriptModel.make(record: DayRecord(day: LocalDay("2026-12-02")!), carryover: nil, webBase: nil, progress: rules, now: now, timeZone: seoulZone)
        guard case .progress(let ruleBubble) = ruleRows.last else { return }
        #expect(ruleBubble.steps.first?.name == "새 요청 확인")
    }

    @Test func openOnlyHidesHandledWork() throws {
        let rows = rows(try record("day-full"), previous: try record("day-basic"), options: TranscriptOptions(filter: .openOnly), now: Self.fullDayNow)
        // 설문 버블에는 할 일 아님 카드만 있었으므로 사라지고, 행동 버블도 사라진다.
        #expect(rows.kinds == ["previousDay", "carriedOver", "dayHeader", "earlierFull", "realtime", "full"])
        #expect(rows.flatMap(\.cards).allSatisfy { $0.isOpen })
        let full = try #require(rows.fullBubbles.first)
        #expect(full.handledTitle == nil)
        #expect(full.handled.isEmpty)
        #expect(full.cards.count == 4)
    }

    @Test func openOnlySaysSoWhenNothingIsLeft() throws {
        var day = try record("day-basic")
        day.actions += [
            UserAction(.done(ref("task:12")), at: at("2026-12-02T14:30:00+09:00")),
            UserAction(.notTodo(ref("chat:2001:2201")), at: at("2026-12-02T14:31:00+09:00")),
        ]
        let rows = rows(day, options: TranscriptOptions(filter: .openOnly), now: "2026-12-02T15:00:00+09:00")
        #expect(rows.kinds == ["dayHeader", "quietRun", "empty"])
        guard case .empty(let empty) = rows.last else { Issue.record("no empty state"); return }
        #expect(empty.kind == .allClear)
    }

    @Test func yesterdaysOpenTodosCarryOverOnce() throws {
        let rows = rows(try record("day-basic"), previous: try record("day-previous"), now: "2026-12-02T15:00:00+09:00")
        #expect(rows.kinds == ["previousDay", "carriedOver", "dayHeader", "realtime", "action", "realtime", "quietRun"])
        #expect(rows[0] == .previousDay(PreviousDay(
            day: LocalDay("2026-12-01")!,
            title: "어제 · 12월 1일 화요일",
            summary: "브리핑 2회 · 미처리 1건 남음"
        )))
        guard case .carriedOver(let group) = rows[1] else { Issue.record("no carried-over group"); return }
        #expect(group.label == "브리핑 · 어제에서 넘어온 미처리 1건")
        #expect(group.cards.map(\.title) == ["로그인 화면 문구 검토"])
        #expect(group.cards[0].isCompact)
        #expect(group.cards[0].isActionable)
        #expect(group.cards[0].due == "12/4(금)까지")
        #expect(group.cards[0].origin == "예시-프로젝트/20 · 11/30(월) 17:40")
    }

    @Test func aTodoReportedAgainIsNotCarriedOver() throws {
        // day-full이 task:12를 다시 알리므로 day-basic에서는 메신저 할 일만 넘어온다.
        let rows = rows(try record("day-full"), previous: try record("day-basic"), now: Self.fullDayNow)
        guard case .previousDay(let previous) = rows[0], case .carriedOver(let group) = rows[1] else {
            Issue.record("no carry-over rows"); return
        }
        #expect(previous.summary == "브리핑 3회 · 미처리 2건 남음")
        #expect(group.cards.map(\.title) == ["주간 보고 초안 공유"])
    }

    @Test func anActionTodayHandlesACarriedOverTodo() throws {
        var day = try record("day-basic")
        day.actions.append(UserAction(.done(ref("task:20")), at: at("2026-12-02T15:00:00+09:00")))
        let all = rows(day, previous: try record("day-previous"), now: "2026-12-02T15:10:00+09:00")
        #expect(all.actionTexts.last == "처리함 · 로그인 화면 문구 검토")
        #expect(all[1].cards.first?.state == .done(at: at("2026-12-02T15:00:00+09:00")))

        let open = rows(day, previous: try record("day-previous"), options: TranscriptOptions(filter: .openOnly), now: "2026-12-02T15:10:00+09:00")
        #expect(!open.kinds.contains("carriedOver"))
    }

    @Test func pastDaysAreCompactAndReadOnly() throws {
        let rows = rows(try record("day-basic"), now: Self.fullDayNow)
        #expect(rows[0] == .dayHeader("어제 · 12월 2일 수요일"))
        let cards = rows.flatMap(\.cards)
        #expect(!cards.isEmpty)
        #expect(cards.allSatisfy { $0.isCompact && !$0.isActionable })
    }

    @Test func theNewBriefingMarkerFollowsWhatWasSeen() throws {
        let day = try record("day-basic")
        let seen = rows(day, options: TranscriptOptions(seenUntil: at("2026-12-02T12:00:00+09:00")), now: "2026-12-02T15:00:00+09:00")
        #expect(seen.kinds == ["dayHeader", "realtime", "action", "newMarker", "realtime", "quietRun"])
        // 아직 본 것이 없거나 모두 새 브리핑이면 표시가 없다.
        let none = rows(day, options: TranscriptOptions(seenUntil: at("2026-12-02T08:00:00+09:00")), now: "2026-12-02T15:00:00+09:00")
        #expect(!none.kinds.contains("newMarker"))
    }

    @Test func aQuietRunIsADivider() throws {
        let rows = rows(try record("day-basic"), now: "2026-12-02T15:00:00+09:00")
        #expect(rows.last == .quietRun("14:20 · 새 항목 없음"))
    }

    @Test func theWorkDayEndIsADividerWhenBriefingsAreOn() throws {
        let day = try record("day-basic")
        let on = rows(day, status: .on(BriefingSettings()), now: "2026-12-02T19:00:00+09:00")
        #expect(on.last == .workEnded("18:30 · 업무 시간이 끝나 브리핑을 멈췄습니다"))
        let off = rows(day, now: "2026-12-02T19:00:00+09:00")
        #expect(!off.kinds.contains("workEnded"))
    }

    @Test func anEmptyTodaySaysWhyInThreeWays() throws {
        let friday = try record("day-empty")
        func empty(_ status: BriefingStatus, now: String, day: DayRecord, previous: DayRecord? = nil) -> EmptyState? {
            if case .empty(let state) = rows(day, previous: previous, status: status, now: now).last { state } else { nil }
        }

        let off = empty(.off, now: "2026-12-04T10:00:00+09:00", day: friday)
        #expect(off?.kind == .off)
        #expect(off?.buttons.map(\.isEnabled) == [false])

        let waiting = empty(.on(BriefingSettings()), now: "2026-12-04T10:00:00+09:00", day: friday)
        #expect(waiting?.kind == .waiting)
        #expect(waiting?.message?.hasPrefix("다음 전체 브리핑은 11:30입니다.") == true)
        // "지금 브리핑"은 오늘 전체 브리핑이라 실시간 감시가 꺼져 있어도, 업무 시간 전이어도 누를 수 있다.
        #expect(waiting?.buttons.first == EmptyState.Button(title: "지금 브리핑", action: .briefNow, isEnabled: true))
        #expect(waiting?.note == "'지금 브리핑'은 오늘 전체 브리핑을 바로 실행합니다. 몇 분 걸립니다.")
        let early = empty(.on(BriefingSettings()), now: "2026-12-04T08:00:00+09:00", day: friday)
        #expect(early?.buttons.first?.isEnabled == true)

        let saturday = DayRecord(day: LocalDay("2026-12-05")!)
        let resting = empty(.on(BriefingSettings()), now: "2026-12-05T10:00:00+09:00", day: saturday, previous: try record("day-full"))
        #expect(resting?.kind == .resting)
        #expect(resting?.message == "업무 시간 밖에는 Dooray와 Slack을 자동으로 조회하지 않습니다. 월요일 09:30에 다시 시작합니다.")
        #expect(resting?.buttons.first == EmptyState.Button(title: "목요일 브리핑 보기", action: .showDay(LocalDay("2026-12-03")!), isEnabled: true))
        #expect(resting?.note == "'지금 브리핑'은 업무 시간 밖에도 오늘 전체 브리핑을 바로 실행합니다")

        let past = empty(.off, now: Self.fullDayNow, day: DayRecord(day: LocalDay("2026-11-28")!))
        #expect(past?.kind == .noRecord)
    }

    @Test func theFooterNamesTheNextRun() {
        let settings = BriefingSettings()
        #expect(TranscriptFooter.make(status: .off, state: .off, now: at(Self.fullDayNow), timeZone: seoulZone).title == "브리핑이 꺼져 있습니다")
        let working = TranscriptFooter.make(status: .on(settings), state: .idle(lastChecked: nil, nextFull: nil), now: at(Self.fullDayNow), timeZone: seoulZone)
        #expect(working == TranscriptFooter(title: "다음 전체 브리핑 17:30", detail: "Claude · opus · 실시간 감시 꺼짐", button: .briefNow(enabled: true)))
        let evening = TranscriptFooter.make(status: .on(settings), state: .outsideHours(nextStart: nil), now: at("2026-12-03T19:00:00+09:00"), timeZone: seoulZone)
        #expect(evening == TranscriptFooter(title: "다음 브리핑 내일 09:30", detail: "업무 시간 밖에는 자동으로 조회하지 않습니다", button: .briefNow(enabled: true)))
    }

    @Test func theDateArrowsMoveThroughDaysWithAFile() {
        let days = ["2026-12-01", "2026-12-02", "2026-12-03"].map { LocalDay($0)! }
        let today = LocalDay("2026-12-03")!
        #expect(DateBar.make(shown: days[1], available: days, today: today) == DateBar(title: "12/2(수)", previous: days[0], next: days[2]))
        #expect(DateBar.make(shown: today, available: days, today: today).next == nil)
        // 오늘은 첫 파일이 생기기 전에도 늘 갈 수 있다.
        let monday = LocalDay("2026-12-07")!
        #expect(DateBar.make(shown: days[2], available: days, today: monday).next == monday)
    }

    @Test func dueAtDecidesOverdueAndDueIsShownAsWritten() throws {
        func todo(_ id: String, due: String?, dueAt: String?) -> Todo {
            Todo(
                refs: [ref("task:\(id)")], title: id, nextAction: "답한다.", due: due, dueAt: dueAt.map(at),
                place: "예시-프로젝트/\(id)", receivedAt: at("2026-12-03T09:00:00+09:00")
            )!
        }
        let briefing = Briefing(
            kind: .realtime, createdAt: at("2026-12-03T09:30:00+09:00"), runner: .claude,
            todos: [
                // 정해진 날짜가 없는 기한은 글로만 보이고 기한 지남이 되지 않는다.
                todo("1", due: "다음 주 초", dueAt: nil),
                // `dueAt`이 없는 예전 기록. 날짜처럼 보여도 글로만 본다.
                todo("2", due: "2026-12-02", dueAt: nil),
                // 기한 지남은 `dueAt`으로 정하고, 글은 적힌 그대로 둔다.
                todo("3", due: "내일 09:00", dueAt: "2026-12-03T09:00:00+09:00"),
                todo("4", due: "12/4(금)", dueAt: "2026-12-05T00:00:00+09:00"),
                todo("5", due: nil, dueAt: nil),
            ],
            coverage: Coverage(checked: [.task: 5])
        )
        let record = DayRecord(day: LocalDay("2026-12-03")!, briefings: [briefing])
        let rows = rows(record, now: "2026-12-03T10:00:00+09:00")
        guard case .realtime(let bubble) = rows.first(where: { $0.kind == "realtime" }) else {
            Issue.record("no realtime bubble"); return
        }
        let cards = Dictionary(uniqueKeysWithValues: bubble.cards.map { ($0.title, $0) })
        #expect(cards["1"]?.due == "다음 주 초까지")
        #expect(cards["1"]?.bar == .due)
        #expect(cards["2"]?.due == "2026-12-02까지")
        #expect(cards["2"]?.isOverdue == false)
        #expect(cards["3"]?.due == "내일 09:00까지 · 1시간 지남")
        #expect(cards["3"]?.bar == .overdue)
        #expect(cards["4"]?.due == "12/4(금)까지")
        #expect(cards["4"]?.bar == .due)
        #expect(cards["5"]?.due == nil)
        #expect(cards["5"]?.bar == TodoCard.Bar.none)
    }
}
