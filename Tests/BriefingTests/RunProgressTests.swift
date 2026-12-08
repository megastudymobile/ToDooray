// Author: JunyoungJung · 2026-12-08
import DooraySync
import Foundation
import Testing
@testable import Briefing

// 만드는 중인 브리핑의 단계: 실행기 출력 한 줄을 진행으로 읽기, 단계 넘기기, 감시기가 보내는 진행.

@Suite struct RunnerActivityTests {
    @Test func claudeToolCallsBecomeSlackReadsOrAnalysis() {
        let slack = #"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"mcp__claude_ai_Slack__slack_read_channel","input":{}}]}}"#
        let answer = #"{"type":"assistant","message":{"content":[{"type":"text","text":"정리합니다"},{"type":"tool_use","name":"StructuredOutput","input":{}}]}}"#
        let thinking = #"{"type":"assistant","message":{"content":[{"type":"thinking","thinking":"Slack을 먼저 본다"}]}}"#
        let result = #"{"type":"result","structured_output":{}}"#

        #expect(RunnerKind.claude.activities(Data(slack.utf8)) == [.readSlack])
        #expect(RunnerKind.claude.activities(Data(answer.utf8)) == [.analyzing])
        #expect(RunnerKind.claude.activities(Data(thinking.utf8)).isEmpty)
        #expect(RunnerKind.claude.activities(Data(result.utf8)).isEmpty)
        #expect(RunnerKind.claude.activities(Data("not json".utf8)).isEmpty)
    }

    @Test func codexCountsFinishedSlackCallsOnce() {
        let started = #"{"type":"item.started","item":{"type":"mcp_tool_call","server":"codex_apps","tool":"slack_search"}}"#
        let finished = #"{"type":"item.completed","item":{"type":"mcp_tool_call","server":"codex_apps","tool":"slack_search"}}"#
        let otherTool = #"{"type":"item.completed","item":{"type":"mcp_tool_call","server":"codex_apps","tool":"calendar_list"}}"#
        let message = #"{"type":"item.completed","item":{"type":"agent_message","text":"{}"}}"#

        #expect(RunnerKind.codex.activities(Data(started.utf8)).isEmpty)
        #expect(RunnerKind.codex.activities(Data(finished.utf8)) == [.readSlack])
        #expect(RunnerKind.codex.activities(Data(otherTool.utf8)).isEmpty)
        #expect(RunnerKind.codex.activities(Data(message.utf8)) == [.analyzing])
    }
}

@Suite struct RunProgressTests {
    let start = at("2026-12-02T14:21:00+09:00")

    @Test func aFullBriefingWalksThroughItsSteps() {
        var progress = RunProgress.full(runner: .claude, readsMail: true, readsSlack: true, startedAt: start)
        #expect(progress.items.map(\.step) == [.messenger, .tasks, .mail, .slack, .analysis])
        #expect((progress.number, progress.total) == (1, 5))
        #expect(progress.state(at: 0) == .now)
        #expect(progress.state(at: 1) == .waiting)

        progress.complete(.messenger, count: 48)
        progress.complete(.tasks, count: 6)
        progress.complete(.mail, count: 3)
        #expect(progress.number == 4)
        #expect(progress.items.map(\.count) == [48, 6, 3, nil, nil])

        let changed1 = progress.apply(.readSlack)
        #expect(changed1)
        let changed2 = progress.apply(.readSlack)
        #expect(changed2)
        #expect(progress.items[3].count == 2)
        let changed3 = progress.apply(.analyzing)
        #expect(changed3)
        #expect(progress.number == 5)
        #expect(progress.state(at: 3) == .done)
    }

    @Test func stepsNeverGoBack() {
        var progress = RunProgress.full(runner: .claude, readsMail: false, readsSlack: true, startedAt: start)
        progress.complete(.messenger, count: 1)
        progress.complete(.tasks, count: 0)
        let changed4 = progress.apply(.analyzing)
        #expect(changed4)
        // 분석에 들어간 뒤 늦게 온 Slack 호출은 단계를 되돌리지 않고 세지도 않는다.
        let changed5 = progress.apply(.readSlack)
        #expect(changed5 == false)
        let changed6 = progress.apply(.analyzing)
        #expect(changed6 == false)
        #expect(progress.number == 4)
        #expect(progress.items[2].count == nil)
    }

    @Test func withoutSlackTheRunnerOnlyAnalyses() {
        var progress = RunProgress.full(runner: .codex, readsMail: false, readsSlack: false, startedAt: start)
        progress.complete(.messenger, count: 2)
        progress.complete(.tasks, count: 1)
        #expect(progress.items.map(\.step) == [.messenger, .tasks, .analysis])
        #expect(progress.number == 3)
        let changed7 = progress.apply(.readSlack)
        #expect(changed7 == false)
    }

    @Test func aRealtimeRunStartsWithItsRequestsDone() {
        let progress = RunProgress.realtime(requests: 2, runner: .claude, judgedByJev: true, readsSlack: true, startedAt: start)
        #expect(progress.items.map(\.step) == [.requests, .slack, .analysis])
        #expect((progress.number, progress.total) == (2, 3))
        #expect(progress.requestCount == 2)
        #expect(progress.judgedByJev)
        #expect(RunProgress.full(runner: .claude, readsMail: false, readsSlack: false, startedAt: start).requestCount == 0)
    }
}

@MainActor
@Suite struct WatcherProgressTests {
    private let room = "201"

    @Test func theFullBriefingReportsEachCollectionStep() async throws {
        let harness = try WatchHarness(at: "2026-12-02T14:21:00+09:00")
        harness.fullOn = true
        await harness.dooray.send("7001", in: room, at: "2026-12-02T10:00:00+09:00")
        await harness.dooray.assign("41", at: "2026-12-02T11:00:00+09:00")

        #expect(await harness.watcher.runFullNow(config: harness.config, sources: harness.dooray))
        await harness.watcher.waitForRun()

        #expect(harness.progress.map(\.number) == [1, 2, 3])
        #expect(harness.progress.last?.items.map(\.step) == [.messenger, .tasks, .analysis])
        #expect(harness.progress.last?.items.map(\.count) == [1, 1, nil])
        #expect(harness.progress.last?.startedAt == at("2026-12-02T14:21:00+09:00"))
        #expect(Set(harness.progress.map(\.id)).count == 1)
        #expect(names(harness.events) == ["fullStarted", "deliveredFull(2)"])
    }

    @Test func aFailedCollectionTakesBackTheProgress() async throws {
        let harness = try WatchHarness(at: "2026-12-02T14:21:00+09:00")
        harness.fullOn = true
        await harness.dooray.failNextScan(with: .unauthorized)

        #expect(await harness.watcher.runFullNow(config: harness.config, sources: harness.dooray) == false)

        #expect(harness.progress.map(\.number) == [1])
        #expect(names(harness.events) == ["doorayUnauthorized", "runAbandoned"])
    }

    @Test func aRealtimeRunFollowsTheRunnersSlackCalls() async throws {
        let harness = try WatchHarness()
        harness.settings.slack = SlackSettings(enabled: true)
        await harness.tick("2026-12-02T10:00:00+09:00")
        await harness.dooray.send("7001", in: room, at: "2026-12-02T10:00:30+09:00")
        await harness.runner.announce([.readSlack, .readSlack, .analyzing])
        await harness.runner.hold()

        await harness.tick("2026-12-02T10:01:00+09:00", waitForRun: false)
        // 실행기가 알린 진행은 감시기 쪽으로 따로 건너온다.
        for _ in 0..<200 where harness.progress.count < 4 {
            try await Task.sleep(for: .milliseconds(5))
        }
        await harness.runner.release()
        await harness.watcher.waitForRun()

        #expect(harness.progress.map(\.number) == [2, 2, 2, 3])
        #expect(harness.progress.last?.items.map(\.count) == [1, 2, nil])
        #expect(harness.progress.first?.judgedByJev == false)
        #expect(names(harness.events).suffix(2) == ["runStarted(1)", "delivered(1)"])
    }
}
