// Author: JunyoungJung · 2026-12-02
import DooraySync
import Foundation
import Testing
@testable import Briefing

/// 받은 메일을 쌓아 두고, 실제 수집처럼 하한과 상한 사이의 것만 돌려주는 메일 서버.
actor FakeMail: MailSource {
    private var messages: [MailMessage] = []
    private(set) var calls: [(since: Date, now: Date)] = []
    private var nextError: MailError?

    func receive(_ uid: String, at time: String, subject: String = "검토 부탁드립니다") {
        messages.append(MailMessage(
            uidValidity: "77", uid: uid, receivedAt: at(time), from: "박팀장 <lead@example.com>", subject: subject, seen: false,
            body: MailBody(uid: uid, text: "기획서 3장을 금요일까지 검토해 주세요.", fromHTML: false, truncated: false)
        ))
    }

    func failNextScan(with error: MailError) {
        nextError = error
    }

    func scanMail(since: Date, now: Date) async throws(MailError) -> MailScan {
        calls.append((since, now))
        if let error = nextError {
            nextError = nil
            throw error
        }
        let found = messages.filter { since <= $0.receivedAt && $0.receivedAt <= now }.sorted { $0.receivedAt > $1.receivedAt }
        return MailScan(uidValidity: "77", messages: found, complete: true, since: since, checkedAt: now)
    }
}

private func mailScan(_ uids: [String]) -> MailScan {
    MailScan(
        uidValidity: "77",
        messages: uids.map { MailMessage(uidValidity: "77", uid: $0, receivedAt: at("2026-12-02T10:03:00+09:00"), from: "a@example.com", subject: "제목", seen: true) },
        complete: true,
        since: at("2026-12-02T09:00:00+09:00"),
        checkedAt: at("2026-12-02T10:10:00+09:00")
    )
}

@Suite struct MailTriggerTests {
    /// 기존 감시의 `mail_rule`: 새 메일은 모두 요청 후보다. 읽은 메일과 보낸 사람은 가리지 않는다.
    @Test func everyNewMailTriggers() {
        let scan = mailScan(["5", "6"])
        #expect(scan.messages.allSatisfy(Triggers.isTrigger))
        #expect(Triggers.refs(in: scan) == [.mail(uidValidity: "77", uid: "5"), .mail(uidValidity: "77", uid: "6")])
        #expect(Triggers.refs(in: mailScan([])) == [])
    }
}

@Suite struct MailInputTests {
    @Test func mailRoundTripsThroughTheRunnerJSON() throws {
        let base = try RunnerAnswerTests.basicInput()
        var scan = mailScan(["31"])
        scan = MailScan(
            uidValidity: scan.uidValidity,
            messages: [scan.messages[0].with(body: MailBody(uid: "31", text: "본문", fromHTML: true, truncated: true))],
            complete: false, since: scan.since, checkedAt: scan.checkedAt
        )
        let input = BriefingInput(kind: .realtime, now: base.now, timeZone: base.timeZone, context: base.context, messenger: nil, tasks: nil, slack: nil, mail: scan)

        let json = try input.json()
        let text = String(decoding: json, as: UTF8.self)
        #expect(text.contains("\"ref\":\"mail:77:31\""))
        #expect(text.contains("\"bodyFromHTML\":true"))
        #expect(try BriefingInput.decode(from: json) == input)
        #expect(input.knownItems[.mail(uidValidity: "77", uid: "31")] == at("2026-12-02T10:03:00+09:00"))
    }

    @Test func inputsWithoutMailStillDecode() throws {
        let input = try RunnerAnswerTests.basicInput()
        #expect(input.mail == nil)
        #expect(try BriefingInput.decode(from: input.json()) == input)
    }

    @Test func answersMayPointAtMailInTheInput() throws {
        let base = try RunnerAnswerTests.basicInput()
        let scan = MailScan(
            uidValidity: "10",
            messages: [MailMessage(uidValidity: "10", uid: "31", receivedAt: at("2026-12-02T09:50:00+09:00"), from: "a@example.com", subject: "결재 요청", seen: false)],
            complete: false, since: at("2026-12-01T18:30:00+09:00"), checkedAt: base.now
        )
        let input = BriefingInput(kind: base.kind, now: base.now, timeZone: base.timeZone, context: base.context, messenger: base.messenger, tasks: base.tasks, slack: nil, mail: scan)
        let checked = try Answer.decode(RunnerAnswerTests.answer("realtime-basic.json")).get()
            .briefing(for: input, runner: .claude, createdAt: input.now)

        // 입력에 없을 때는 버리던 mail:10:31을 이제 받아들인다.
        #expect(checked.droppedRefs == ["task:777", "nonsense"])
        let mailTodo = try #require(checked.briefing.todos.first { $0.refs.contains(.mail(uidValidity: "10", uid: "31")) })
        #expect(mailTodo.receivedAt == at("2026-12-02T09:50:00+09:00"))
        #expect(checked.briefing.coverage.checked[.mail] == 1)
        #expect(checked.briefing.coverage.partial.contains("메일: 새 메일이 많아 최근 140통만 확인"))
    }
}

@MainActor
@Suite struct MailWatchTests {
    private func harness(sources: Set<RealtimeSource>) throws -> (WatchHarness, FakeMail) {
        let harness = try WatchHarness()
        harness.settings.realtime.sources = sources
        let mail = FakeMail()
        harness.watcher.mailSource = mail
        return (harness, mail)
    }

    @Test func newMailRunsARealtimeBriefingWithTheMailInItsInput() async throws {
        let (harness, mail) = try harness(sources: [.mail])

        // 처음에는 기준 시각만 잡는다.
        await harness.tick("2026-12-02T10:00:00+09:00")
        #expect(await mail.calls.isEmpty)
        #expect(harness.watcher.saved.mailCheckedAt == at("2026-12-02T10:00:00+09:00"))

        await mail.receive("5", at: "2026-12-02T10:03:00+09:00")
        // 메일은 업무와 같은 주기(기본 10분)로 확인한다.
        await harness.tick("2026-12-02T10:05:00+09:00")
        #expect(await mail.calls.isEmpty)

        let events = await harness.tick("2026-12-02T10:10:00+09:00")
        let calls = await mail.calls
        #expect(calls.count == 1)
        // 시계 차이로 놓치지 않게 지난 확인보다 2분 앞부터 읽는다.
        #expect(calls.first?.since == at("2026-12-02T09:58:00+09:00"))
        #expect(events.contains(.runStarted(count: 1, at: at("2026-12-02T10:10:00+09:00"))))

        let input = try #require(await harness.runner.inputs.first)
        #expect(input.mail?.messages.map(\.uid) == ["5"])
        #expect(input.mail?.messages.first?.body?.text == "기획서 3장을 금요일까지 검토해 주세요.")
        #expect(input.messenger == nil)
        #expect(harness.watcher.saved.mailCheckedAt == at("2026-12-02T10:10:00+09:00"))

        // 다시 읽은 같은 메일로는 다시 실행하지 않는다.
        await harness.tick("2026-12-02T10:20:00+09:00")
        #expect(await harness.runner.inputs.count == 1)
    }

    @Test func mailIsNotReadUnlessItIsARealtimeSource() async throws {
        let (harness, mail) = try harness(sources: [.chat])
        await harness.tick("2026-12-02T10:00:00+09:00")
        await harness.tick("2026-12-02T10:30:00+09:00")
        #expect(await mail.calls.isEmpty)
        #expect(harness.watcher.saved.mailCheckedAt == nil)
    }

    @Test func aMailFailureKeepsTheCursorAndDoesNotStopTheMessenger() async throws {
        let (harness, mail) = try harness(sources: [.chat, .mail])
        await harness.tick("2026-12-02T10:00:00+09:00")

        await mail.failNextScan(with: .authFailed)
        await harness.dooray.send("7001", in: "201", at: "2026-12-02T10:05:00+09:00")
        await harness.tick("2026-12-02T10:10:00+09:00")

        #expect(harness.watcher.saved.mailCheckedAt == at("2026-12-02T10:00:00+09:00"))
        let input = try #require(await harness.runner.inputs.first)
        #expect(input.messenger?.messages.map(\.id) == ["7001"])
        #expect(input.mail == nil)
    }

    @Test func runNowChecksMailWithoutWaitingForThePollInterval() async throws {
        let (harness, mail) = try harness(sources: [.mail])
        await harness.tick("2026-12-02T10:00:00+09:00")
        await mail.receive("6", at: "2026-12-02T10:01:00+09:00")

        harness.now = at("2026-12-02T10:02:00+09:00")
        #expect(await harness.watcher.runNow(config: harness.config, sources: harness.dooray))
        await harness.watcher.waitForRun()
        #expect(await mail.calls.count == 1)
        #expect(await harness.runner.inputs.first?.mail?.messages.map(\.uid) == ["6"])
    }
}
