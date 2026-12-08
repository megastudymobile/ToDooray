// Author: JunyoungJung · 2026-12-08
import DooraySync
import Foundation
import Testing
@testable import Briefing

/// 메시지 ID별로 정해 둔 확률이나 실패를 돌려주고, 받은 요청을 기록하는 판정기. 물은 질문의 답만
/// 돌려주고, 정해 두지 않은 질문과 메시지는 0을 돌려준다.
actor FakeJudge: TriggerJudging {
    private(set) var requests: [JevRequest] = []
    private var results: [String: Result<JevAnswers, JevFailure>] = [:]

    func answer(_ messageID: String, asksMe: Double) {
        answer(messageID, [.asksMe: asksMe])
    }

    func answer(_ messageID: String, _ answers: JevAnswers) {
        results[messageID] = .success(answers)
    }

    /// 메시지 ID별로 물은 질문.
    func questions(for messageID: String) -> [JevQuestion]? {
        requests.first { request in
            if case .chat(_, let id) = request.ref { id == messageID } else { false }
        }?.questions
    }

    func fail(_ messageID: String, with failure: JevFailure) {
        results[messageID] = .failure(failure)
    }

    /// 물어본 메시지 ID.
    var askedIDs: [String] {
        requests.map { request in
            if case .chat(_, let id) = request.ref { id } else { "" }
        }
    }

    func judge(_ requests: [JevRequest]) async -> [ItemRef: Result<JevAnswers, JevFailure>] {
        self.requests += requests
        var answers: [ItemRef: Result<JevAnswers, JevFailure>] = [:]
        for request in requests {
            guard case .chat(_, let id) = request.ref else { continue }
            switch results[id] {
            case .failure(let failure):
                answers[request.ref] = .failure(failure)
            case .success(let set):
                answers[request.ref] = .success(Dictionary(uniqueKeysWithValues: request.questions.map { ($0, set[$0] ?? 0) }))
            case nil:
                answers[request.ref] = .success(Dictionary(uniqueKeysWithValues: request.questions.map { ($0, 0.0) }))
            }
        }
        return answers
    }
}

private let direct = "201"
private let group = "301"

/// `time`에 틱을 돌려 트리거된 메시지 ID. 실행을 붙잡아 두고 실행이 가져간 요청을 본 뒤 놓아준다.
/// 실행기 입력에는 트리거되지 않은 메시지도 맥락으로 들어가므로 입력이 아니라 요청을 본다.
@MainActor
private func triggeredIDs(_ harness: WatchHarness, at time: String) async -> [String] {
    await harness.runner.hold()
    await harness.tick(time, waitForRun: false)
    let refs = harness.watcher.machine.inFlight.union(harness.watcher.machine.pending)
    await harness.runner.release()
    await harness.watcher.waitForRun()
    return refs.compactMap { ref in
        if case .chat(_, let id) = ref { id } else { nil }
    }.sorted()
}

@MainActor
@Suite struct WatcherJevTests {
    /// 1:1 방과 그룹 방을 열고 기준 시각을 잡은 하네스. Jev 판정이 켜져 있다.
    private func judgedHarness() async throws -> (WatchHarness, FakeJudge) {
        let harness = try WatchHarness()
        let judge = harness.useJudge()
        harness.settings.realtime.jevEnabled = true
        await harness.dooray.openRoom(direct, kind: .direct)
        await harness.dooray.openRoom(group, kind: .group)
        await harness.tick("2026-12-02T10:00:00+09:00")
        return (harness, judge)
    }

    @Test func jevDecidesInsteadOfTheTriggerRules() async throws {
        let (harness, judge) = try await judgedHarness()
        // 규칙은 이름 없는 그룹 방 메시지를 놓치고, 1:1 인사는 트리거한다.
        await harness.dooray.send("7001", in: group, at: "2026-12-02T10:00:10+09:00", text: "이 화면 QA 결과 언제쯤 받을 수 있을까요?")
        await harness.dooray.send("7002", in: direct, at: "2026-12-02T10:00:20+09:00", text: "넵 감사합니다!")
        await judge.answer("7001", asksMe: 0.92)
        await judge.answer("7002", asksMe: 0.02)

        #expect(await triggeredIDs(harness, at: "2026-12-02T10:01:00+09:00") == ["7001"])
        let request = try #require(await judge.requests.first { $0.ref == .chat(roomID: group, messageID: "7001") })
        #expect(request.questions == [.asksMe, .team, .outage])
        #expect(request.state == .chat(me: "김담당", roomKind: .group, room: "", sender: "이동료", text: "이 화면 QA 결과 언제쯤 받을 수 있을까요?"))
    }

    @Test func whenTheToggleIsOffTheTriggerRulesDecideAndJevIsNotAsked() async throws {
        let (harness, judge) = try await judgedHarness()
        harness.settings.realtime.jevEnabled = false
        await harness.dooray.send("7001", in: group, at: "2026-12-02T10:00:10+09:00", text: "이 화면 QA 결과 언제쯤 받을 수 있을까요?")
        await harness.dooray.send("7002", in: direct, at: "2026-12-02T10:00:20+09:00", text: "넵 감사합니다!")
        await judge.answer("7001", asksMe: 0.92)

        #expect(await triggeredIDs(harness, at: "2026-12-02T10:01:00+09:00") == ["7002"])
        #expect(await judge.requests.isEmpty)
    }

    @Test func myOwnMessagesAreNotAsked() async throws {
        let (harness, judge) = try await judgedHarness()
        await harness.dooray.send("7001", in: direct, at: "2026-12-02T10:00:10+09:00", from: nil, text: "자료 보내 드렸어요")

        #expect(names(await harness.tick("2026-12-02T10:01:00+09:00")) == ["checked"])
        #expect(await judge.requests.isEmpty)
    }

    /// 0.7 이상은 트리거, 0.3 미만은 트리거 아님, 그 사이는 트리거.
    @Test(arguments: [(0.95, true), (0.7, true), (0.69, true), (0.5, true), (0.3, true), (0.29, false), (0.02, false)])
    func theThresholdsDecideTheTrigger(asksMe: Double, triggers: Bool) async throws {
        let (harness, judge) = try await judgedHarness()
        await harness.dooray.send("7001", in: group, at: "2026-12-02T10:00:10+09:00", text: "다음에 시간 날 때 이야기해요")
        await judge.answer("7001", asksMe: asksMe)

        #expect(await triggeredIDs(harness, at: "2026-12-02T10:01:00+09:00") == (triggers ? ["7001"] : []))
    }

    @Test func alreadyReportedMessagesAreNotAsked() async throws {
        let (harness, judge) = try await judgedHarness()
        try await harness.store.append(briefing([todo(.chat(roomID: direct, messageID: "7001"))], at: "2026-12-02T09:50:00+09:00"))
        await harness.dooray.send("7001", in: direct, at: "2026-12-02T10:00:10+09:00")
        await harness.dooray.send("7002", in: direct, at: "2026-12-02T10:00:20+09:00")

        await harness.tick("2026-12-02T10:01:00+09:00")
        #expect(await judge.askedIDs == ["7002"])
    }

    @Test func messagesHandledTodayAreNotAskedAgain() async throws {
        let (harness, judge) = try await judgedHarness()
        // 실행이 판단했지만 할 일로 알리지 않은 메시지. 알린 기록에는 없고, 오늘 처리한 요청에만 있다.
        await harness.runner.reportNothing()
        // 확인 시각과 같은 순간에 온 메시지는 다음 확인이 같은 하한부터 다시 읽는다.
        await harness.dooray.send("7001", in: direct, at: "2026-12-02T10:01:00+09:00")
        await judge.answer("7001", asksMe: 0.9)
        #expect(await triggeredIDs(harness, at: "2026-12-02T10:01:00+09:00") == ["7001"])

        #expect(names(await harness.tick("2026-12-02T10:02:00+09:00")) == ["checked"])
        #expect(await judge.askedIDs == ["7001"])
        #expect(await harness.dooray.messengerCalls.last?.since[direct] == at("2026-12-02T10:01:00+09:00"))
    }

    @Test func eachRoomKindIsAskedItsQuestions() async throws {
        let (harness, judge) = try await judgedHarness()
        await harness.dooray.send("7001", in: direct, at: "2026-12-02T10:00:10+09:00", text: "PR 리뷰 부탁드려요")
        await harness.dooray.send("7002", in: group, at: "2026-12-02T10:00:20+09:00", text: "금요일까지 점검 결과 올려 주세요")
        await harness.dooray.sendFromBot("7003", in: group, at: "2026-12-02T10:00:30+09:00", text: "배포 완료")

        await harness.tick("2026-12-02T10:01:00+09:00")

        #expect(await judge.questions(for: "7001") == [.asksMe, .outage])
        #expect(await judge.questions(for: "7002") == [.asksMe, .team, .outage])
        #expect(await judge.questions(for: "7003") == [.outage])
    }

    @Test func aTeamDirectiveWithoutMyNameTriggers() async throws {
        let (harness, judge) = try await judgedHarness()
        await harness.dooray.send("7001", in: group, at: "2026-12-02T10:00:10+09:00", text: "이번 주 금요일까지 각자 담당 화면 접근성 점검 결과를 위키에 올려 주세요.")
        await judge.answer("7001", [.asksMe: 0.1, .team: 0.99, .outage: 0.01])

        #expect(await triggeredIDs(harness, at: "2026-12-02T10:01:00+09:00") == ["7001"])
    }

    @Test func botMessagesTriggerOnlyOnAnOutage() async throws {
        let (harness, judge) = try await judgedHarness()
        // 긴급 낱말이 없는 장애 알림과, 긴급 낱말만 있는 지난 장애 이야기.
        await harness.dooray.sendFromBot("7001", in: group, at: "2026-12-02T10:00:10+09:00", text: "결제 API 5xx 비율 12% (지난 5분)")
        await harness.dooray.sendFromBot("7002", in: group, at: "2026-12-02T10:00:20+09:00", text: "지난주 장애 회고 문서가 등록되었습니다")
        await judge.answer("7001", [.outage: 0.97])
        await judge.answer("7002", [.outage: 0.04])

        #expect(await triggeredIDs(harness, at: "2026-12-02T10:01:00+09:00") == ["7001"])
    }

    @Test func anOutageRunsWithoutWaitingForTheCooldown() async throws {
        let (harness, judge) = try await judgedHarness()
        await harness.dooray.send("7001", in: direct, at: "2026-12-02T10:00:10+09:00", text: "PR 리뷰 부탁드려요")
        await judge.answer("7001", asksMe: 0.99)
        await harness.tick("2026-12-02T10:01:00+09:00")

        // 장애가 아니면 마지막 실행 뒤 대기 시간(5분)을 기다린다.
        await harness.dooray.send("7002", in: direct, at: "2026-12-02T10:01:30+09:00", text: "이것도 봐 주세요")
        await judge.answer("7002", asksMe: 0.95)
        #expect(await harness.tick("2026-12-02T10:02:00+09:00") == [.detected(count: 1, runAt: at("2026-12-02T10:06:00+09:00"))])

        // 장애는 같은 틱에 바로 실행하고, 기다리던 요청도 함께 가져간다.
        await harness.dooray.send("7003", in: group, at: "2026-12-02T10:02:30+09:00", text: "지금 결제 API에서 500 에러가 계속 나고 있습니다.")
        await judge.answer("7003", [.asksMe: 0.85, .team: 0.11, .outage: 0.98])
        let events = await harness.tick("2026-12-02T10:03:00+09:00")
        #expect(names(events) == ["detected(2)", "runStarted(2)", "delivered(2)"])
        #expect(events.first == .detected(count: 2, runAt: at("2026-12-02T10:03:00+09:00")))
    }

    @Test func anOutageDuringARunRunsRightAfterIt() async throws {
        let (harness, judge) = try await judgedHarness()
        await harness.runner.hold()
        await harness.dooray.send("7001", in: direct, at: "2026-12-02T10:00:10+09:00", text: "PR 리뷰 부탁드려요")
        await judge.answer("7001", asksMe: 0.99)
        await harness.tick("2026-12-02T10:01:00+09:00", waitForRun: false)

        await harness.dooray.send("7002", in: group, at: "2026-12-02T10:01:30+09:00", text: "iOS 앱 크래시율이 30분 전부터 급증했습니다.")
        await judge.answer("7002", [.asksMe: 0.05, .team: 0.02, .outage: 0.98])
        await harness.tick("2026-12-02T10:02:00+09:00", waitForRun: false)
        // 실행 중인 브리핑은 기다린다.
        #expect(await harness.runner.inputs.count == 1)
        #expect(harness.watcher.machine.pending.count == 1)

        // 실행이 끝나면 다음 틱을 기다리지 않고, 대기 시간 없이 바로 다음 실행을 시작한다.
        harness.now = at("2026-12-02T10:03:00+09:00")
        await harness.runner.release()
        await harness.watcher.waitForRun()

        let inputs = await harness.runner.inputs
        #expect(inputs.count == 2)
        #expect(inputs.last?.messenger?.messages.map(\.id) == ["7002"])
        #expect(names(Array(harness.events.suffix(4))) == ["delivered(1)", "detected(1)", "runStarted(1)", "delivered(1)"])
        #expect(harness.watcher.machine.pending.isEmpty)
    }

    @Test func aCancelledRunIsNotStartedAgainRightAway() async throws {
        let (harness, judge) = try await judgedHarness()
        await harness.runner.failNext(.cancelled)
        await harness.dooray.send("7001", in: direct, at: "2026-12-02T10:00:10+09:00")
        await judge.answer("7001", asksMe: 0.99)

        await harness.tick("2026-12-02T10:01:00+09:00")

        // 취소(앱 종료)는 다음 틱을 기다린다. 끝나자마자 다시 실행하는 것은 장애 요청뿐이다.
        #expect(await harness.runner.inputs.count == 1)
        #expect(harness.watcher.machine.pending.count == 1)
    }

    @Test func aRequestDuringARunThatIsNotAnOutageWaitsForTheCooldown() async throws {
        let (harness, judge) = try await judgedHarness()
        await harness.runner.hold()
        await harness.dooray.send("7001", in: direct, at: "2026-12-02T10:00:10+09:00")
        await judge.answer("7001", asksMe: 0.99)
        await harness.tick("2026-12-02T10:01:00+09:00", waitForRun: false)
        await harness.dooray.send("7002", in: direct, at: "2026-12-02T10:01:30+09:00")
        await judge.answer("7002", asksMe: 0.99)
        await harness.tick("2026-12-02T10:02:00+09:00", waitForRun: false)

        harness.now = at("2026-12-02T10:03:00+09:00")
        await harness.runner.release()
        await harness.watcher.waitForRun()

        #expect(await harness.runner.inputs.count == 1)
        #expect(harness.watcher.machine.runAt == at("2026-12-02T10:08:00+09:00"))
    }

    @Test func aFailedCallFallsBackToTheTriggerRules() async throws {
        let (harness, judge) = try await judgedHarness()
        await harness.dooray.send("7001", in: direct, at: "2026-12-02T10:00:10+09:00", text: "넵 감사합니다!")
        await harness.dooray.send("7002", in: group, at: "2026-12-02T10:00:20+09:00", text: "이 화면 QA 결과 언제쯤 받을 수 있을까요?")
        await harness.dooray.send("7003", in: group, at: "2026-12-02T10:00:30+09:00", text: "김담당님 확인 부탁드립니다")
        await judge.fail("7001", with: .timedOut)
        await judge.fail("7002", with: .missingKey)
        await judge.fail("7003", with: .serverError(status: 503))

        // 규칙: 1:1 방과 내 이름은 트리거, 이름 없는 그룹 방 메시지는 아님.
        #expect(await triggeredIDs(harness, at: "2026-12-02T10:01:00+09:00") == ["7001", "7003"])
    }

    @Test func aNewlyAssignedTaskStillFollowsTheTriggerRules() async throws {
        let (harness, judge) = try await judgedHarness()
        await harness.dooray.assign("801", at: "2026-12-02T10:04:00+09:00")

        #expect(names(await harness.tick("2026-12-02T10:10:00+09:00")) == ["detected(1)", "runStarted(1)", "delivered(1)"])
        #expect(await harness.runner.inputs.last?.tasks?.tasks.map(\.id) == ["801"])
        #expect(await judge.requests.isEmpty)
    }
}

/// `fixtures/briefing/jev/virtual-cases.json`: spec #2의 가상 사례 24건과 실측 확률.
private struct VirtualCases: Decodable {
    struct Case: Decodable {
        let id: String
        /// asks_me | team_directive | outage | none | ambiguous
        let expect: String
        let roomKind: String
        let from: String
        let text: String
        /// `answerOrder` 순서의 실측 확률(한국어 문구).
        let ko: [Double]
    }

    let answerOrder: [String]
    let cases: [Case]

    static func load() throws -> VirtualCases {
        try JSONDecoder().decode(VirtualCases.self, from: Data(contentsOf: fixturesRoot.appending(path: "jev/virtual-cases.json")))
    }
}

@MainActor
@Suite struct WatcherJevVirtualCaseTests {
    /// 가짜 판정기가 실측 확률을 돌려줄 때 감시기가 트리거하는 메시지. spec #2의 실측 결과와 같아야 한다:
    /// 진짜 요청 10건은 하나도 놓치지 않고, 필요 없는 12건 가운데 n08과 n10(둘 다 사이 구간)만 트리거한다.
    @Test func theMeasuredProbabilitiesMissNothingAndRunTwoUnneededCases() async throws {
        let file = try VirtualCases.load()
        let harness = try WatchHarness()
        let judge = harness.useJudge()
        harness.settings.realtime.jevEnabled = true
        for entry in file.cases {
            await harness.dooray.openRoom("room-\(entry.id)", kind: entry.roomKind == "direct" ? .direct : .group)
            let answers = Dictionary(uniqueKeysWithValues: zip(file.answerOrder, entry.ko).map { (JevQuestion(rawValue: $0.0)!, $0.1) })
            await judge.answer(entry.id, answers)
        }
        await harness.tick("2026-12-02T10:00:00+09:00")
        for (index, entry) in file.cases.enumerated() {
            let second = String(format: "%02d", index + 1)
            await harness.dooray.send(entry.id, in: "room-\(entry.id)", at: "2026-12-02T10:00:\(second)+09:00", from: entry.from, text: entry.text)
        }

        await harness.runner.hold()
        await harness.tick("2026-12-02T10:01:00+09:00", waitForRun: false)
        let triggered = Set(harness.watcher.machine.inFlight.union(harness.watcher.machine.pending).compactMap { ref -> String? in
            if case .chat(_, let id) = ref { id } else { nil }
        })
        await harness.runner.release()
        await harness.watcher.waitForRun()

        let real = file.cases.filter { !["none", "ambiguous"].contains($0.expect) }.map(\.id)
        let unneeded = file.cases.filter { $0.expect == "none" }.map(\.id)
        #expect(real.count == 10)
        #expect(unneeded.count == 12)
        #expect(real.filter { !triggered.contains($0) } == [])
        #expect(unneeded.filter { triggered.contains($0) } == ["n08", "n10"])
        // 바로 실행은 진행 중인 장애 둘뿐이다. 지난 장애 회고(n09)와 앱 버그 질문(h01, outage 0.32)은 아니다.
        let requests = await judge.requests
        let runsNow = file.cases.filter { entry in
            guard let request = requests.first(where: { $0.ref == .chat(roomID: "room-\(entry.id)", messageID: entry.id) }) else { return false }
            let answers = Dictionary(uniqueKeysWithValues: request.questions.map { question in
                (question, entry.ko[file.answerOrder.firstIndex(of: question.rawValue)!])
            })
            return JevJudgment.runsNow(answers)
        }.map(\.id)
        #expect(runsNow == ["p03", "p07"])
        // 모두 Jev에 물었다. 내 이름은 실측의 `me.name`이 아니라 감시기가 Dooray에서 읽은 이름이다.
        #expect(requests.count == 24)
        #expect(requests.allSatisfy { request in
            if case .chat(let me, _, _, _, _) = request.state { me == "김담당" } else { false }
        })
    }
}
