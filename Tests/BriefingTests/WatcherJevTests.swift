// Author: JunyoungJung · 2026-12-08
import DooraySync
import Foundation
import Testing
@testable import Briefing

/// 메시지 ID별로 정해 둔 확률이나 실패를 돌려주고, 받은 요청을 기록하는 판정기. 정해 두지 않은
/// 메시지는 모든 질문에 0을 돌려준다.
actor FakeJudge: TriggerJudging {
    private(set) var requests: [JevRequest] = []
    private var results: [String: Result<JevAnswers, JevFailure>] = [:]

    func answer(_ messageID: String, asksMe: Double) {
        results[messageID] = .success([.asksMe: asksMe])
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
            answers[request.ref] = results[id] ?? .success(Dictionary(uniqueKeysWithValues: request.questions.map { ($0, 0.0) }))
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
        #expect(request.questions == [.asksMe])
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

    /// 봇에는 장애 질문(outage)만 물어야 한다. 그 질문이 생기기 전까지는 트리거 규칙(긴급 낱말)으로
    /// 판정해, 지금 잡히는 봇 장애 알림을 놓치지 않는다.
    @Test func botMessagesStayOnTheTriggerRules() async throws {
        let (harness, judge) = try await judgedHarness()
        await harness.dooray.sendFromBot("7001", in: group, at: "2026-12-02T10:00:10+09:00", text: "[incident] 결제 API 응답 지연")
        await harness.dooray.sendFromBot("7002", in: group, at: "2026-12-02T10:00:20+09:00", text: "배포 완료")

        #expect(await triggeredIDs(harness, at: "2026-12-02T10:01:00+09:00") == ["7001"])
        #expect(await judge.requests.isEmpty)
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
