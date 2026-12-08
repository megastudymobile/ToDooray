// Author: JunyoungJung · 2026-12-02
import Briefing
import Foundation
import Testing
@testable import ToDoorayApp

private let seoulZone = TimeZone(identifier: "Asia/Seoul")!
/// 수요일 14:20.
private let afternoon = at("2026-12-02T14:20:00+09:00")

/// `fixtures/briefing/realtime-two.json`: 14:02 실시간 브리핑, 할 일 2건(업무 하나, 메신저 하나).
private func realtimeTwo() throws -> Briefing {
    let url = URL(filePath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appending(path: "fixtures/briefing/realtime-two.json")
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return try decoder.decode(Briefing.self, from: Data(contentsOf: url))
}

private func briefing(todos titles: [String], at time: String, kind: Briefing.Kind = .realtime) -> Briefing {
    Briefing(
        kind: kind,
        createdAt: at(time),
        runner: .claude,
        todos: titles.enumerated().map { index, title in
            Todo(refs: [ItemRef("task:\(index + 1)")!], title: title, nextAction: "답한다.", place: "예시", receivedAt: at(time))!
        },
        coverage: Coverage()
    )
}

/// 브리핑이 켜진 수요일 14:20의 브리핑 탭 아래 줄. 기본 설정이라 전체 브리핑은 09:30부터 2시간마다다.
private func footer(_ state: BriefingState, now: Date = afternoon) -> TranscriptFooter {
    TranscriptFooter.make(status: .on(BriefingSettings()), state: state, now: now, timeZone: seoulZone)
}

private let unreadTwo = UnreadBriefing(
    count: 2,
    firstTitle: "결제 오류 재현 결과 공유",
    at: at("2026-12-02T14:02:00+09:00"),
    briefingID: nil,
    day: nil
)

// MARK: - 메뉴바 제목과 브리핑 탭 아래 줄

@Suite struct BriefingFooterTests {
    /// 와이어프레임 01-4의 상태. (상태, 메뉴바 브리핑 표시, 아래 줄 제목, 설명, 단추)
    @Test func everyStateMatchesTheWireframe() {
        struct Case {
            var state: BriefingState
            var badge: TitleBadge?
            var title: String
            var detail: String?
            var button: TranscriptFooter.Button
        }
        let cases: [Case] = [
            Case(
                state: .idle(lastChecked: afternoon, nextFull: at("2026-12-02T15:30:00+09:00")),
                badge: nil, title: "다음 전체 브리핑 15:30", detail: "Claude · opus · 실시간 감시 꺼짐", button: .briefNow(enabled: true)
            ),
            Case(
                state: .detected(count: 2, runAt: at("2026-12-02T14:23:00+09:00")),
                badge: nil, title: "새 요청 2건 감지", detail: "3분 뒤에 확인합니다", button: .checkNow
            ),
            Case(
                state: .running(count: 2, startedAt: at("2026-12-02T14:19:18+09:00")),
                badge: nil, title: "새 요청 2건을 확인하는 중", detail: "0:42 경과", button: .briefNow(enabled: false)
            ),
            // 읽지 않은 브리핑은 아래 줄을 바꾸지 않고 메뉴바와 머리 카드로 알린다.
            Case(
                state: .unread(unreadTwo),
                badge: .unread(count: 2), title: "다음 전체 브리핑 15:30", detail: "Claude · opus · 실시간 감시 꺼짐", button: .briefNow(enabled: true)
            ),
            Case(
                state: .problem(.loginRequired(.claude), pending: 2),
                badge: .problem, title: "브리핑을 실행하지 못함", detail: "Claude 로그인 필요 · 대기 2건", button: .openSettings
            ),
        ]
        for item in cases {
            let made = footer(item.state)
            #expect(TitleBadge.make(item.state) == item.badge, "\(item.state.name)")
            #expect(made.title == item.title, "\(item.state.name)")
            #expect(made.detail == item.detail, "\(item.state.name)")
            #expect(made.button == item.button, "\(item.state.name)")
        }
    }

    @Test func outsideWorkHoursAndOffShowNoStateButTheSchedule() {
        let evening = at("2026-12-02T19:00:00+09:00")
        #expect(TitleBadge.make(.outsideHours(nextStart: nil)) == nil)
        #expect(footer(.outsideHours(nextStart: at("2026-12-03T09:30:00+09:00")), now: evening) == TranscriptFooter(
            title: "다음 브리핑 내일 09:30", detail: "업무 시간 밖에는 자동으로 조회하지 않습니다", button: .briefNow(enabled: true)
        ))
        let off = TranscriptFooter.make(status: .off, state: .off, now: afternoon, timeZone: seoulZone)
        #expect(off == TranscriptFooter(title: "브리핑이 꺼져 있습니다", button: .briefNow(enabled: false)))
    }

    @Test func onlyTheRunningFooterTicks() {
        #expect(footer(.running(count: 1, startedAt: afternoon)).ticksEverySecond == true)
        #expect(footer(.detected(count: 1, runAt: afternoon)).ticksEverySecond == false)
        #expect(footer(.running(count: 1, startedAt: at("2026-12-02T14:07:55+09:00"))).detail == "12:05 경과")
        // 오늘 전체 브리핑은 새 요청 수가 없다.
        #expect(footer(.running(count: 0, startedAt: at("2026-12-02T14:07:55+09:00"))).title == "오늘 전체 브리핑을 만드는 중")
    }

    @Test func theMakingFooterCountsSteps() {
        var full = RunProgress.full(runner: .claude, readsMail: true, readsSlack: true, startedAt: at("2026-12-02T14:19:33+09:00"))
        full.complete(.messenger, count: 48)
        full.complete(.tasks, count: 6)
        full.complete(.mail, count: 3)
        let making = TranscriptFooter.make(
            status: .on(BriefingSettings()), state: .running(count: 0, startedAt: full.startedAt), progress: full,
            now: afternoon, timeZone: seoulZone
        )
        #expect(making == TranscriptFooter(
            title: "오늘 전체 브리핑을 만드는 중", detail: "4/5 단계 · 0:27 경과", button: .briefNow(enabled: false), ticksEverySecond: true
        ))

        let realtime = RunProgress.realtime(requests: 2, runner: .claude, judgedByJev: true, readsSlack: false, startedAt: at("2026-12-02T14:19:18+09:00"))
        // 읽지 않은 브리핑이 있어도 만드는 중을 보여 준다. 실행이 멈춘 문제만 그보다 앞선다.
        let overUnread = TranscriptFooter.make(
            status: .on(BriefingSettings()), state: .unread(unreadTwo), progress: realtime, now: afternoon, timeZone: seoulZone
        )
        #expect(overUnread.title == "새 요청 2건을 확인하는 중")
        #expect(overUnread.detail == "2/2 단계 · 0:42 경과")
        let stopped = TranscriptFooter.make(
            status: .on(BriefingSettings()), state: .problem(.timedOut, pending: 0), progress: realtime, now: afternoon, timeZone: seoulZone
        )
        #expect(stopped.isProblem)
    }

    @Test func progressLastsUntilTheRunEnds() {
        var monitor = BriefingMonitor()
        let start = at("2026-12-02T14:21:00+09:00")
        let full = RunProgress.full(runner: .claude, readsMail: false, readsSlack: false, startedAt: start)
        _ = monitor.handle(.progress(full), now: at("2026-12-02T14:21:00+09:00"), timeZone: seoulZone)
        #expect(monitor.progress == full)
        #expect(monitor.state == .running(count: 0, startedAt: start))

        // 실시간 확인의 Dooray 인증 실패는 실행을 멈추지 않는다.
        _ = monitor.handle(.failed(.doorayAuth, pending: 0), now: at("2026-12-02T14:21:10+09:00"), timeZone: seoulZone)
        #expect(monitor.progress == full)
        _ = monitor.handle(.runAbandoned(nextFull: nil), now: at("2026-12-02T14:21:20+09:00"), timeZone: seoulZone)
        #expect(monitor.progress == nil)
        #expect(monitor.state == .problem(.doorayAuth, pending: 0))

        _ = monitor.handle(.progress(full), now: at("2026-12-02T14:22:00+09:00"), timeZone: seoulZone)
        _ = monitor.handle(.failed(.timedOut, pending: 0), now: at("2026-12-02T14:22:30+09:00"), timeZone: seoulZone)
        #expect(monitor.progress == nil)

        _ = monitor.handle(.progress(full), now: at("2026-12-02T14:23:00+09:00"), timeZone: seoulZone)
        _ = monitor.handle(.turnedOff, now: at("2026-12-02T14:23:30+09:00"), timeZone: seoulZone)
        #expect(monitor.progress == nil)
    }

    @Test func anAbandonedRunGoesBackToIdle() {
        var monitor = BriefingMonitor()
        let full = RunProgress.full(runner: .claude, readsMail: false, readsSlack: false, startedAt: afternoon)
        let next = at("2026-12-02T15:30:00+09:00")
        _ = monitor.handle(.progress(full), now: at("2026-12-02T14:20:00+09:00"), timeZone: seoulZone)
        _ = monitor.handle(.runAbandoned(nextFull: next), now: at("2026-12-02T14:20:01+09:00"), timeZone: seoulZone)
        #expect(monitor.state == .idle(lastChecked: nil, nextFull: next))
    }

    @Test func onlyTheStoppedFooterIsAProblem() {
        #expect(footer(.problem(.timedOut, pending: 1)).isProblem == true)
        #expect(footer(.running(count: 1, startedAt: afternoon)).isProblem == false)
        #expect(footer(.detected(count: 1, runAt: afternoon)).isProblem == false)
    }

    @Test func leavesOutWhatItDoesNotKnow() {
        #expect(footer(.detected(count: 1, runAt: at("2026-12-02T14:19:00+09:00"))).detail == "곧 확인합니다")
        #expect(footer(.problem(.doorayAuth, pending: 0)).detail == "Dooray 토큰 확인 필요")
        #expect(footer(.problem(.runnerMissing(.codex), pending: 3)).detail == "Codex 설치되지 않음 · 대기 3건")
    }
}

@Suite struct BadgedTitleTests {
    private let base = StatusTitle(symbol: .normal, full: "디자인 리뷰 반영", compact: "9")

    /// (브리핑 표시, 단계, 메뉴바 글)
    @Test func eachFormShowsTheBadgeAtItsWidth() {
        let cases: [(TitleBadge?, TitleLadder.Form, String)] = [
            (nil, .full, "디자인 리뷰 반영"),
            (nil, .compact, "9"),
            (nil, .iconOnly, ""),
            (.unread(count: 2), .full, "디자인 리뷰 반영 • 새 요청 2"),
            (.unread(count: 2), .dot, "디자인 리뷰 반영 •"),
            (.unread(count: 2), .compact, "9 •"),
            (.unread(count: 2), .iconOnly, "•"),
            (.problem, .full, "디자인 리뷰 반영 !"),
            (.problem, .compact, "9 !"),
            (.problem, .iconOnly, "!"),
        ]
        for (badge, form, text) in cases {
            #expect(base.badged(badge).text(for: form) == text, "\(String(describing: badge)) \(form)")
        }
    }

    @Test func onlyAnUnreadBadgeHasADotForm() {
        #expect(base.badged(.unread(count: 2)).hasDotForm)
        #expect(!base.badged(.problem).hasDotForm)
        #expect(!base.hasDotForm)
    }

    @Test func anEmptyTaskTitleStillShowsTheBadge() {
        let quiet = StatusTitle(symbol: .normal, full: "", compact: "")
        #expect(quiet.badged(.unread(count: 1)).text(for: .full) == "• 새 요청 1")
        #expect(quiet.badged(.unread(count: 1)).text(for: .dot) == "•")
    }

    @Test func theTaskTitleItselfIsUnchanged() throws {
        let state = AppState.loaded(Snapshot(tasks: try basicTasks(), projects: [], fetchedAt: noon))
        let title = StatusTitle.make(state: state, filter: .showAll, display: TaskDisplay(), now: noon, calendar: seoul)
        #expect(title.badge == nil)
        #expect(title.text(for: .full) == "디자인 리뷰 반영")
    }
}

@Suite struct TitleLadderDotTests {
    @Test func aNarrowBarShortensTheBadgeBeforeTheTaskTitle() {
        var ladder = TitleLadder()
        ladder.titleChanged(fullWidth: 220, dotWidth: 150)
        #expect(ladder.form == .full)
        ladder.itemWasHidden()
        #expect(ladder.form == .dot)
        ladder.itemWasHidden()
        #expect(ladder.form == .compact)
        ladder.itemWasHidden()
        #expect(ladder.form == .iconOnly)
    }

    @Test func withoutABadgeTheDotStepIsSkipped() {
        var ladder = TitleLadder()
        ladder.titleChanged(fullWidth: 220)
        ladder.itemWasHidden()
        #expect(ladder.form == .compact)
    }

    @Test func aNarrowerDotTitleGetsAnotherTry() {
        var ladder = TitleLadder()
        ladder.titleChanged(fullWidth: 220, dotWidth: 150)
        ladder.itemWasHidden()
        ladder.itemWasHidden()
        #expect(ladder.form == .compact)

        ladder.titleChanged(fullWidth: 230, dotWidth: 160)
        #expect(ladder.form == .compact)
        ladder.titleChanged(fullWidth: 230, dotWidth: 120)
        #expect(ladder.form == .dot)
    }

    @Test func readingTheBriefingBringsTheFullTitleBack() {
        var ladder = TitleLadder()
        ladder.titleChanged(fullWidth: 220, dotWidth: 150)
        ladder.itemWasHidden()
        #expect(ladder.form == .dot)
        // "새 요청"이 사라지면 제목이 짧아진다.
        ladder.titleChanged(fullWidth: 140)
        #expect(ladder.form == .full)
    }

    @Test func aMenuBarChangeRetriesTheDotForm() {
        var ladder = TitleLadder()
        ladder.titleChanged(fullWidth: 220, dotWidth: 150)
        ladder.itemWasHidden()
        ladder.itemWasHidden()
        ladder.environmentChanged()
        #expect(ladder.form == .full)
        ladder.itemWasHidden()
        #expect(ladder.form == .dot)
    }
}

// MARK: - 상태 리듀서와 알림 규칙

@Suite struct BriefingMonitorTests {
    /// 가짜 시계: 일마다 정해 준 시각에 처리한다.
    private func run(_ events: [(String, BriefingEvent)], on monitor: inout BriefingMonitor) -> [BriefingAlert] {
        events.flatMap { time, event in monitor.handle(event, now: at(time), timeZone: seoulZone) }
    }

    @Test func onlyTheFirstOfConsecutiveFailuresAlerts() {
        var monitor = BriefingMonitor()
        let alerts = run([
            ("2026-12-02T10:00:00+09:00", .detected(count: 2, runAt: at("2026-12-02T10:05:00+09:00"))),
            ("2026-12-02T10:05:00+09:00", .runStarted(count: 2, at: at("2026-12-02T10:05:00+09:00"))),
            ("2026-12-02T10:05:10+09:00", .failed(.loginRequired(.claude), pending: 2)),
            ("2026-12-02T10:10:00+09:00", .runStarted(count: 2, at: at("2026-12-02T10:10:00+09:00"))),
            ("2026-12-02T10:10:10+09:00", .failed(.loginRequired(.claude), pending: 2)),
            ("2026-12-02T10:11:00+09:00", .detected(count: 3, runAt: at("2026-12-02T10:16:00+09:00"))),
            ("2026-12-02T10:16:10+09:00", .failed(.timedOut, pending: 3)),
        ], on: &monitor)
        #expect(alerts == [.problem(.loginRequired(.claude), pending: 2)])
        // 느낌표는 실패가 이어지는 동안 남고, 대기 수는 새 감지를 따른다.
        #expect(monitor.state == .problem(.timedOut, pending: 3))
    }

    @Test func aSuccessEndsTheStreak() {
        var monitor = BriefingMonitor()
        let alerts = run([
            ("2026-12-02T10:00:00+09:00", .failed(.timedOut, pending: 1)),
            ("2026-12-02T10:30:00+09:00", .checked(at: at("2026-12-02T10:30:00+09:00"), nextFull: nil)),
            ("2026-12-02T11:00:00+09:00", .failed(.timedOut, pending: 1)),
            ("2026-12-02T11:30:00+09:00", .delivered(briefing(todos: ["회신"], at: "2026-12-02T11:30:00+09:00"), nextFull: nil)),
            ("2026-12-02T12:00:00+09:00", .failed(.doorayAuth, pending: 0)),
        ], on: &monitor)
        #expect(alerts.filter { if case .problem = $0 { true } else { false } }.count == 3)
    }

    @Test func turningOffOrEndingTheDayEndsTheStreakToo() {
        var monitor = BriefingMonitor()
        let alerts = run([
            ("2026-12-02T17:50:00+09:00", .failed(.doorayAuth, pending: 0)),
            ("2026-12-02T18:00:00+09:00", .outsideHours(nextStart: at("2026-12-03T09:30:00+09:00"))),
            ("2026-12-03T09:31:00+09:00", .failed(.doorayAuth, pending: 0)),
            ("2026-12-03T10:00:00+09:00", .turnedOff),
            ("2026-12-03T10:01:00+09:00", .failed(.doorayAuth, pending: 0)),
        ], on: &monitor)
        #expect(alerts == Array(repeating: .problem(.doorayAuth, pending: 0), count: 3))
    }

    @Test func theFallbackNoticeGoesOutOncePerLocalDay() {
        var monitor = BriefingMonitor()
        let fellBack = BriefingEvent.modelFellBack(model: "opus · medium")
        let alerts = run([
            ("2026-12-02T09:40:00+09:00", fellBack),
            ("2026-12-02T13:00:00+09:00", fellBack),
            ("2026-12-02T23:59:00+09:00", fellBack),
            // 서울 기준 다음 날 0시 1분. UTC로는 아직 12월 2일이다.
            ("2026-12-03T00:01:00+09:00", fellBack),
            ("2026-12-03T15:00:00+09:00", fellBack),
            ("2026-12-04T09:30:00+09:00", fellBack),
        ], on: &monitor)
        #expect(alerts == Array(repeating: .modelFellBack(model: "opus · medium"), count: 3))
        // 안내는 상태를 바꾸지 않는다. 브리핑이 계속되는 문제다.
        #expect(monitor.state == .off)
    }

    @Test func aDeliveredBriefingIsUnreadUntilSeen() throws {
        var monitor = BriefingMonitor()
        let two = try realtimeTwo()
        let alerts = monitor.handle(.delivered(two, nextFull: at("2026-12-02T15:30:00+09:00")), now: two.createdAt, timeZone: seoulZone)
        #expect(alerts == [.briefing(two)])
        #expect(monitor.state == .unread(UnreadBriefing(
            count: 2,
            firstTitle: "결제 오류 재현 결과 공유",
            at: two.createdAt,
            briefingID: two.id,
            day: LocalDay(year: 2026, month: 12, day: 2)
        )))

        _ = monitor.handle(.unreadSeen, now: afternoon, timeZone: seoulZone)
        #expect(monitor.state == .idle(lastChecked: two.createdAt, nextFull: at("2026-12-02T15:30:00+09:00")))
    }

    @Test func unreadBriefingsAddUpAndFollowTheNewest() {
        var monitor = BriefingMonitor()
        let first = briefing(todos: ["앱 버전 확인"], at: "2026-12-02T11:20:00+09:00")
        let second = briefing(todos: ["결제 오류 재현 결과 공유", "주간 보고 초안 공유"], at: "2026-12-02T14:02:00+09:00")
        _ = run([
            ("2026-12-02T11:20:00+09:00", .delivered(first, nextFull: nil)),
            ("2026-12-02T14:02:00+09:00", .delivered(second, nextFull: nil)),
        ], on: &monitor)
        guard case .unread(let unread) = monitor.state else {
            Issue.record("expected unread, got \(monitor.state)")
            return
        }
        #expect(unread.count == 3)
        #expect(unread.firstTitle == "결제 오류 재현 결과 공유")
        #expect(unread.briefingID == second.id)
    }

    @Test func aBriefingWithoutTodosNeitherAlertsNorMarksUnread() {
        var monitor = BriefingMonitor()
        let quiet = briefing(todos: [], at: "2026-12-02T14:20:00+09:00")
        #expect(monitor.handle(.delivered(quiet, nextFull: nil), now: afternoon, timeZone: seoulZone) == [])
        #expect(monitor.state == .idle(lastChecked: afternoon, nextFull: nil))
    }

    @Test func aFullBriefingAlwaysAlertsAndReplacesTheUnreadCount() {
        var monitor = BriefingMonitor()
        let realtime = briefing(todos: ["앱 버전 확인"], at: "2026-12-02T11:20:00+09:00")
        let full = briefing(todos: ["앱 버전 확인", "주간 보고"], at: "2026-12-02T11:30:00+09:00", kind: .full)
        let next = at("2026-12-02T13:30:00+09:00")
        _ = run([("2026-12-02T11:20:00+09:00", .delivered(realtime, nextFull: nil))], on: &monitor)
        // 전체 브리핑은 남은 할 일 전부라 앞서 읽지 않은 실시간 할 일을 담고 있다. 개수를 더하지 않는다.
        #expect(monitor.handle(.delivered(full, nextFull: next), now: full.createdAt, timeZone: seoulZone) == [.briefing(full)])
        guard case .unread(let unread) = monitor.state else {
            Issue.record("expected unread, got \(monitor.state)")
            return
        }
        #expect(unread.count == 2)
        #expect(unread.briefingID == full.id)

        // 할 일이 없는 전체 브리핑도 알린다. 읽지 않은 표시는 그대로 둔다.
        let quiet = briefing(todos: [], at: "2026-12-02T13:30:00+09:00", kind: .full)
        #expect(monitor.handle(.delivered(quiet, nextFull: nil), now: quiet.createdAt, timeZone: seoulZone) == [.briefing(quiet)])
        #expect(monitor.state == .unread(unread))
        _ = monitor.handle(.unreadSeen, now: quiet.createdAt, timeZone: seoulZone)
        #expect(monitor.state == .idle(lastChecked: quiet.createdAt, nextFull: nil))
    }

    @Test func aProblemCoversUnreadUntilItClears() {
        var monitor = BriefingMonitor()
        let one = briefing(todos: ["앱 버전 확인"], at: "2026-12-02T11:20:00+09:00")
        _ = run([
            ("2026-12-02T11:20:00+09:00", .delivered(one, nextFull: nil)),
            ("2026-12-02T12:00:00+09:00", .failed(.timedOut, pending: 1)),
        ], on: &monitor)
        #expect(monitor.state == .problem(.timedOut, pending: 1))
        _ = monitor.handle(.checked(at: at("2026-12-02T12:30:00+09:00"), nextFull: nil), now: at("2026-12-02T12:30:00+09:00"), timeZone: seoulZone)
        #expect(monitor.state.name == "unread")
    }

    @Test func theUnreadCountStaysUnderAProblemAndClearsWhenSeen() {
        var monitor = BriefingMonitor()
        #expect(monitor.unreadCount == 0)
        let two = briefing(todos: ["결제 오류 재현 결과 공유", "주간 보고 초안 공유"], at: "2026-12-02T11:20:00+09:00")
        _ = run([
            ("2026-12-02T11:20:00+09:00", .delivered(two, nextFull: nil)),
            ("2026-12-02T12:00:00+09:00", .failed(.timedOut, pending: 1)),
        ], on: &monitor)
        // 메뉴바와 브리핑 탭 아래 줄은 문제를 보이지만, 패널 머리의 미확인 브리핑 수는 그대로 2다.
        #expect(monitor.state == .problem(.timedOut, pending: 1))
        #expect(monitor.unreadCount == 2)
        #expect(monitor.unread?.briefingID == two.id)
        _ = monitor.handle(.unreadSeen, now: afternoon, timeZone: seoulZone)
        #expect(monitor.unreadCount == 0)
        #expect(monitor.unread == nil)
    }

    @Test func detectingAndRunningOnlyChangeThePanelRow() {
        var monitor = BriefingMonitor()
        _ = run([("2026-12-02T14:20:00+09:00", .detected(count: 2, runAt: at("2026-12-02T14:23:00+09:00")))], on: &monitor)
        #expect(TitleBadge.make(monitor.state) == nil)
        _ = run([("2026-12-02T14:23:00+09:00", .runStarted(count: 2, at: at("2026-12-02T14:23:00+09:00")))], on: &monitor)
        #expect(monitor.state == .running(count: 2, startedAt: at("2026-12-02T14:23:00+09:00")))
        #expect(TitleBadge.make(monitor.state) == nil)
    }

    @Test func forcingAProblemCountsAsAStreak() {
        var monitor = BriefingMonitor()
        monitor.force(.problem(.doorayAuth, pending: 0))
        #expect(monitor.handle(.failed(.doorayAuth, pending: 0), now: afternoon, timeZone: seoulZone) == [])
        monitor.force(.idle(lastChecked: nil, nextFull: nil))
        #expect(monitor.handle(.failed(.doorayAuth, pending: 0), now: afternoon, timeZone: seoulZone).count == 1)
    }
}

// MARK: - 알림

@Suite struct BriefingNotificationTests {
    @Test func theBodyFollowsTheNotifyStyle() throws {
        let two = try realtimeTwo()
        let summary = BriefingNotification.make(.briefing(two), style: .summary, timeZone: seoulZone)
        #expect(summary.title == "실시간 브리핑")
        #expect(summary.body == "새 할 일 2건: 업무 · 결제 오류 재현 결과 공유")
        let count = BriefingNotification.make(.briefing(two), style: .count, timeZone: seoulZone)
        #expect(count.body == "새 요청 2건을 감지했습니다.")
        #expect(summary.id == count.id)
    }

    @Test func theSourceNameComesFromTheFirstTodo() {
        let chat = Briefing(
            kind: .realtime,
            createdAt: afternoon,
            runner: .codex,
            todos: [Todo(refs: [ItemRef("chat:2001:2201")!], title: "주간 보고 초안 공유", nextAction: "올린다.", place: "예시 팀 방", receivedAt: afternoon)!],
            coverage: Coverage()
        )
        let made = BriefingNotification.make(.briefing(chat), style: .summary, timeZone: seoulZone)
        #expect(made.title == "실시간 브리핑")
        #expect(made.body == "새 할 일 1건: 메신저 · 주간 보고 초안 공유")
    }

    @Test func aFullBriefingCountsWhatIsLeftAndWhatIsDone() {
        let full = Briefing(
            kind: .full,
            createdAt: afternoon,
            runner: .claude,
            todos: [Todo(refs: [ItemRef("chat:2001:2201")!], title: "주간 보고 초안 공유", nextAction: "올린다.", place: "예시 팀 방", receivedAt: afternoon)!],
            handled: [Handled(refs: [ItemRef("chat:2001:2202")!], summary: "테스트 계정 요청", evidence: "13:10에 답함", place: "예시 팀 방")],
            coverage: Coverage()
        )
        for style in NotifyStyle.allCases {
            let made = BriefingNotification.make(.briefing(full), style: style, timeZone: seoulZone)
            #expect(made.title == "오늘 전체 브리핑")
            #expect(made.body == "미처리 1건 · 처리 1건")
            #expect(made.target == .briefing(id: full.id, day: LocalDay(containing: afternoon, in: seoulZone)))
        }
    }

    @Test func problemsAndTheFallbackOpenSettings() {
        let login = BriefingNotification.make(.problem(.loginRequired(.claude), pending: 2), style: .summary, timeZone: seoulZone)
        #expect(login.title == "Claude · 로그인 필요")
        #expect(login.body == "대기 중인 요청 2건은 로그인 뒤에 다시 확인합니다")
        #expect(login.target == .settings)
        let missing = BriefingNotification.make(.problem(.runnerMissing(.codex), pending: 0), style: .count, timeZone: seoulZone)
        #expect(missing.title == "Codex · 설치되지 않음")
        #expect(missing.body == "codex 실행 파일을 찾지 못했습니다")
        let fallback = BriefingNotification.make(.modelFellBack(model: "opus · medium"), style: .summary, timeZone: seoulZone)
        #expect(fallback.title == "기본 모델로 대신 실행했습니다")
        #expect(fallback.body == "고른 모델(opus · medium)로 시작하지 못했습니다. 브리핑은 나갔습니다")
        #expect(fallback.target == .settings)
    }

    /// 와이어프레임 02-1의 문제 알림 다섯 가지와, 대기 건이 없을 때의 문장.
    @Test func problemNotificationsMatchTheWireframe() {
        func made(_ problem: BriefingProblem, pending: Int) -> (title: String, body: String) {
            let notification = BriefingNotification.make(.problem(problem, pending: pending), style: .summary, timeZone: seoulZone)
            return (notification.title, notification.body)
        }
        #expect(made(.runnerMissing(.claude), pending: 2) == ("Claude · 설치되지 않음", "claude 실행 파일을 찾지 못했습니다"))
        #expect(made(.loginRequired(.claude), pending: 2) == ("Claude · 로그인 필요", "대기 중인 요청 2건은 로그인 뒤에 다시 확인합니다"))
        #expect(made(.timedOut, pending: 2) == ("브리핑을 중단했습니다", "10분 안에 끝나지 않았습니다. 대기 중인 요청은 5분 뒤에 다시 확인합니다"))
        #expect(made(.doorayAuth, pending: 2) == ("Dooray에 연결하지 못했습니다", "업무 목록과 브리핑이 모두 멈춥니다"))
        #expect(made(.runFailed, pending: 2) == ("브리핑을 실행하지 못했습니다", "대기 중인 요청 2건은 대기 시간이 지나면 다시 확인합니다"))
        #expect(made(.loginRequired(.claude), pending: 0).body == "로그인 뒤에 브리핑을 다시 시작합니다")
        #expect(made(.runFailed, pending: 0).body == "다음 새 요청 때 다시 실행합니다")
    }

    /// 같은 원인의 알림은 식별자가 같아 알림 센터에서 하나로 바뀐다.
    @Test func theSameCauseReplacesTheEarlierNotification() {
        func id(_ problem: BriefingProblem, pending: Int) -> String {
            BriefingNotification.make(.problem(problem, pending: pending), style: .summary, timeZone: seoulZone).id
        }
        #expect(id(.loginRequired(.claude), pending: 2) == id(.loginRequired(.claude), pending: 0))
        #expect(id(.runFailed, pending: 1) == id(.runFailed, pending: 3))
        #expect(id(.runFailed, pending: 1) != id(.timedOut, pending: 1))
    }
}

/// 알림 센터 대신 보낸 알림을 기록한다.
@MainActor
private final class FakeNotificationCenter: NotificationCenterClient {
    var status = NotificationAuthorization.notDetermined
    var added: [BriefingNotification] = []
    var requests = 0
    var failure: (any Error)?

    func authorization() async -> NotificationAuthorization { status }

    func requestAuthorization() async throws -> Bool {
        requests += 1
        status = .authorized
        return true
    }

    func add(_ notification: BriefingNotification) async throws {
        if let failure { throw failure }
        added.append(notification)
    }

    func delivered() async -> [DeliveredNotification] {
        added.map { DeliveredNotification(id: $0.id, title: $0.title, body: $0.body, date: afternoon, target: $0.target) }
    }
}

private struct NotAllowed: LocalizedError {
    var errorDescription: String? { "Notifications are not allowed for this application" }
}

@MainActor
@Suite struct NotifierTests {
    @Test func clickingABriefingNotificationOpensThatBriefing() async throws {
        let center = FakeNotificationCenter()
        let notifier = Notifier(center: center, timeZone: seoulZone)
        var opened: [NotificationTarget] = []
        notifier.onOpen = { opened.append($0) }

        let two = try realtimeTwo()
        let post = await notifier.post(.briefing(two), style: .summary)
        #expect(post.error == nil)
        let sent = try #require(center.added.first)

        // 알림 센터가 돌려주는 userInfo는 [AnyHashable: Any]다.
        let userInfo: [AnyHashable: Any] = sent.target.userInfo
        notifier.open(userInfo: userInfo)
        #expect(opened == [.briefing(id: two.id, day: LocalDay(year: 2026, month: 12, day: 2)!)])
    }

    @Test func aProblemNotificationOpensSettingsAndForeignOnesAreIgnored() async {
        let center = FakeNotificationCenter()
        let notifier = Notifier(center: center, timeZone: seoulZone)
        var opened: [NotificationTarget] = []
        notifier.onOpen = { opened.append($0) }

        _ = await notifier.post(.problem(.timedOut, pending: 1), style: .summary)
        notifier.open(userInfo: center.added[0].target.userInfo)
        notifier.open(userInfo: ["target": "briefing", "briefingID": "not-a-uuid", "day": "2026-12-02"])
        notifier.open(userInfo: ["aps": "other"])
        #expect(opened == [.settings])
    }

    @Test func postingNeverAsksForPermission() async throws {
        let center = FakeNotificationCenter()
        center.failure = NotAllowed()
        let notifier = Notifier(center: center, timeZone: seoulZone)
        let post = await notifier.post(.problem(.doorayAuth, pending: 0), style: .summary)
        #expect(post.error == "Notifications are not allowed for this application")
        #expect(center.requests == 0)
        #expect(await notifier.authorization() == .notDetermined)

        #expect(try await notifier.requestAuthorization())
        #expect(center.requests == 1)
        #expect(await notifier.authorization() == .authorized)
    }
}

/// 감시기의 일(`WatchEvent`)을 상태의 일로 바꾸는 표.
@Suite struct WatchEventMappingTests {
    @Test(arguments: [
        (RunFailure.notInstalled, BriefingProblem.runnerMissing(.codex)),
        (.notLoggedIn, .loginRequired(.codex)),
        (.timedOut, .timedOut),
        (.failed(exitCode: 3), .runFailed),
        (.emptyAnswer, .runFailed),
        (.invalidAnswer("todos"), .runFailed),
        (.missingInstructions, .runFailed),
    ])
    func runFailuresBecomeProblems(_ failure: RunFailure, _ problem: BriefingProblem) {
        #expect(BriefingEvent(.runFailed(failure, runner: .codex, pending: 2)) == .failed(problem, pending: 2))
    }

    @Test func aCancelledRunIsNotAProblem() {
        #expect(BriefingEvent(.runFailed(.cancelled, runner: .claude, pending: 1)) == nil)
    }

    @Test func theRestPassThrough() {
        #expect(BriefingEvent(.doorayUnauthorized(pending: 3)) == .failed(.doorayAuth, pending: 3))
        #expect(BriefingEvent(.checked(at: afternoon)) == .checked(at: afternoon, nextFull: nil))
        let next = at("2026-12-02T15:30:00+09:00")
        #expect(BriefingEvent(.checked(at: afternoon), nextFull: next) == .checked(at: afternoon, nextFull: next))
        // 실시간 감시가 꺼져 있으면 확인 시각 없이 다음 전체 브리핑만 보인다.
        #expect(BriefingEvent(.waitingForFull, nextFull: next) == .checked(at: nil, nextFull: next))
        #expect(BriefingEvent(.fullStarted(at: afternoon, slot: afternoon)) == .runStarted(count: 0, at: afternoon))
        let full = briefing(todos: [], at: "2026-12-02T14:20:00+09:00", kind: .full)
        #expect(BriefingEvent(.delivered(full), nextFull: next) == .delivered(full, nextFull: next))
        #expect(BriefingEvent(.modelFellBack(ModelChoice(model: "opus", effort: .medium))) == .modelFellBack(model: "opus · medium"))
        #expect(BriefingEvent(.modelFellBack(ModelChoice(model: "", effort: .high))) == .modelFellBack(model: "high"))
    }

    @Test func repeatedRunFailuresAlertOnce() {
        var monitor = BriefingMonitor()
        let watched: [WatchEvent] = [
            .detected(count: 1, runAt: afternoon),
            .runStarted(count: 1, at: afternoon),
            .runFailed(.failed(exitCode: 3), runner: .claude, pending: 1),
            .detected(count: 2, runAt: afternoon.addingTimeInterval(300)),
            .runStarted(count: 2, at: afternoon.addingTimeInterval(300)),
            .runFailed(.emptyAnswer, runner: .claude, pending: 2),
        ]
        let alerts = watched.compactMap { BriefingEvent($0) }.flatMap { monitor.handle($0, now: afternoon, timeZone: seoulZone) }
        #expect(alerts == [.problem(.runFailed, pending: 1)])
        #expect(monitor.state == .problem(.runFailed, pending: 2))
    }

    @Test func theRunFailedProblemHasCopy() {
        #expect(footer(.problem(.runFailed, pending: 2)).detail == "AI 실행 실패 · 대기 2건")
        let notification = BriefingNotification.make(.problem(.runFailed, pending: 2), style: .summary, timeZone: seoulZone)
        #expect(notification.title == "브리핑을 실행하지 못했습니다")
    }
}
