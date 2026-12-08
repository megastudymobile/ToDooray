// Author: JunyoungJung · 2026-12-02
import DooraySync
import Foundation
import Testing
@testable import Briefing

// 감시기가 오늘 전체 브리핑을 실시간 감시와 같은 틱에서 돌리는지 확인한다. `WatchHarness`(가짜
// Dooray, 가짜 실행기, 실제 기록 저장소, 가짜 시계)를 같이 쓴다. 2026-12-02는 수요일이고 전체
// 브리핑은 09:30, 11:30, 13:30, 15:30, 17:30이다.

private let room = "201"

@MainActor
private func fullHarness(at start: String) throws -> WatchHarness {
    let harness = try WatchHarness(at: start)
    harness.fullOn = true
    return harness
}

/// 오늘 09:30 전체 브리핑이 이미 돈 것으로 기록해, 테스트가 11:30 슬롯부터 보게 한다.
@MainActor
private func recordMorningFull(_ harness: WatchHarness, reporting refs: [ItemRef] = []) async throws {
    let todos = refs.map { Todo(refs: [$0], title: "아침에 알린 일", nextAction: "답장", place: "1:1", receivedAt: at("2026-12-02T09:00:00+09:00"))! }
    try await harness.store.append(Briefing(kind: .full, createdAt: at("2026-12-02T09:36:00+09:00"), runner: .claude, todos: todos, coverage: Coverage()))
}

@MainActor
@Suite struct WatcherFullTests {
    @Test func theFullBriefingRunsAtItsSlotAndRealtimeDoesNotRepeatIt() async throws {
        let harness = try fullHarness(at: "2026-12-02T11:25:00+09:00")
        try await recordMorningFull(harness)
        #expect(names(await harness.tick("2026-12-02T11:25:00+09:00")) == ["checked"])

        // 11:29와 11:30 틱 사이에 온 요청은 실시간 감시보다 전체 브리핑이 먼저 읽는다.
        await harness.dooray.send("7000", in: room, at: "2026-12-02T11:29:30+09:00")
        let fullTick = await harness.tick("2026-12-02T11:30:00+09:00")
        #expect(names(fullTick) == ["fullStarted", "deliveredFull(1)"])
        #expect(fullTick.first == .fullStarted(at: at("2026-12-02T11:30:00+09:00"), slot: at("2026-12-02T11:30:00+09:00")))

        // 전체 브리핑이 읽은 범위까지 커서가 옮겨졌으므로 다음 실시간 확인은 같은 요청을 다시 알리지 않는다.
        #expect(harness.watcher.saved.rooms[room] == at("2026-12-02T11:30:00+09:00"))
        #expect(harness.watcher.saved.chatCheckedAt == at("2026-12-02T11:30:00+09:00"))
        #expect(names(await harness.tick("2026-12-02T11:31:00+09:00")) == ["checked"])
        #expect(names(await harness.tick("2026-12-02T11:39:00+09:00")) == ["checked"])

        // 그 뒤에 온 요청은 실시간 브리핑으로 알린다.
        await harness.dooray.send("7001", in: room, at: "2026-12-02T11:39:30+09:00")
        #expect(names(await harness.tick("2026-12-02T11:40:00+09:00")) == ["detected(1)", "runStarted(1)", "delivered(1)"])

        let inputs = await harness.runner.inputs
        #expect(inputs.map(\.kind) == [.full, .realtime])
        #expect(inputs[1].messenger?.messages.map(\.id) == ["7001"])
        let stored = try await harness.stored()
        #expect(stored.map(\.kind) == [.full, .full, .realtime])
        #expect(stored[1].todos.flatMap(\.refs) == [.chat(roomID: room, messageID: "7000")])
        #expect(stored[1].createdAt == at("2026-12-02T11:30:00+09:00"))
        #expect(stored[2].todos.flatMap(\.refs) == [.chat(roomID: room, messageID: "7001")])
    }

    @Test func theFullInputCoversTheDayAndMarksWhatWasReported() async throws {
        let harness = try fullHarness(at: "2026-12-02T11:30:00+09:00")
        try await recordMorningFull(harness, reporting: [.chat(roomID: room, messageID: "6000")])
        await harness.dooray.send("5999", in: room, at: "2026-12-01T17:00:00+09:00")
        await harness.dooray.send("6000", in: room, at: "2026-12-02T09:00:00+09:00")
        await harness.dooray.send("6001", in: room, at: "2026-12-02T11:10:00+09:00")
        // 어제 퇴근(18:30) 뒤에 배정된 업무와 그 전에 배정된 업무.
        await harness.dooray.assign("801", at: "2026-12-01T19:00:00+09:00")
        await harness.dooray.assign("800", at: "2026-12-01T18:00:00+09:00")

        #expect(names(await harness.tick("2026-12-02T11:30:00+09:00")) == ["fullStarted", "deliveredFull(3)"])

        let input = try #require(await harness.runner.inputs.first)
        #expect(input.kind == .full)
        // 메신저는 방마다 오늘 00:00부터, 업무는 직전 근무일 퇴근 시각부터 읽는다.
        let call = try #require(await harness.dooray.messengerCalls.last)
        #expect(call.since.isEmpty)
        #expect(call.defaultSince == at("2026-12-02T00:00:00+09:00"))
        #expect(await harness.dooray.taskCalls == [at("2026-12-01T18:30:00+09:00")])
        #expect(input.messenger?.messages.map(\.id).sorted() == ["6000", "6001"])
        #expect(input.tasks?.tasks.map(\.id) == ["801"])
        // 오늘 이미 알린 항목에 표시가 붙는다. 신규인지는 앱이 기록으로 가린다.
        #expect(input.reported == [.chat(roomID: room, messageID: "6000")])
        #expect(String(decoding: try input.json(), as: UTF8.self).components(separatedBy: #""reported":true"#).count == 2)
    }

    @Test func theFullBriefingTakesPriorityOverAPendingRealtimeRun() async throws {
        let harness = try fullHarness(at: "2026-12-02T11:15:00+09:00")
        harness.settings.realtime.cooldownMinutes = 10
        try await recordMorningFull(harness)
        #expect(names(await harness.tick("2026-12-02T11:15:00+09:00")) == ["checked"])
        await harness.dooray.send("7000", in: room, at: "2026-12-02T11:19:30+09:00")
        #expect(names(await harness.tick("2026-12-02T11:20:00+09:00")) == ["detected(1)", "runStarted(1)", "delivered(1)"])

        // 11:27의 요청은 대기 시간 때문에 11:30에 실행할 차례다. 같은 때 전체 브리핑 차례가 오면 전체
        // 브리핑 하나만 돌고, 대기 중이던 요청은 전체 브리핑이 함께 가져간다.
        await harness.dooray.send("7001", in: room, at: "2026-12-02T11:26:30+09:00")
        #expect(names(await harness.tick("2026-12-02T11:27:00+09:00")) == ["detected(1)"])
        #expect(harness.watcher.machine.runAt == at("2026-12-02T11:30:00+09:00"))
        #expect(names(await harness.tick("2026-12-02T11:30:00+09:00")) == ["fullStarted", "deliveredFull(2)"])
        #expect(harness.watcher.machine.pending.isEmpty)
        #expect(harness.watcher.machine.phase == .idle)
        #expect(names(await harness.tick("2026-12-02T11:41:00+09:00")) == ["checked"])
        #expect(await harness.runner.inputs.map(\.kind) == [.realtime, .full])
    }

    @Test func aRealtimeRunInFlightFinishesBeforeTheFullBriefing() async throws {
        let harness = try fullHarness(at: "2026-12-02T11:25:00+09:00")
        try await recordMorningFull(harness)
        #expect(names(await harness.tick("2026-12-02T11:25:00+09:00")) == ["checked"])
        await harness.dooray.send("7000", in: room, at: "2026-12-02T11:28:30+09:00")
        await harness.runner.hold()
        #expect(names(await harness.tick("2026-12-02T11:29:00+09:00", waitForRun: false)) == ["detected(1)", "runStarted(1)"])

        // 실행 중에는 전체 브리핑 차례가 와도 시작하지 않는다.
        _ = await harness.tick("2026-12-02T11:30:00+09:00", waitForRun: false)
        #expect(harness.watcher.machine.runningKind == .realtime)
        #expect(await harness.runner.inputs.count == 1)

        await harness.runner.release()
        await harness.watcher.waitForRun()
        #expect(names(await harness.tick("2026-12-02T11:31:00+09:00")) == ["fullStarted", "deliveredFull(1)"])
        let full = try #require(await harness.runner.inputs.last)
        // 앞선 실시간 브리핑이 알린 요청은 전체 브리핑 입력에 이미 알린 것으로 표시된다.
        #expect(full.reported == [.chat(roomID: room, messageID: "7000")])
        #expect(names(await harness.tick("2026-12-02T11:32:00+09:00")) == ["checked"])
    }

    @Test func aRequestReadAgainDuringTheFullRunIsNotAnnouncedTwice() async throws {
        let harness = try fullHarness(at: "2026-12-02T11:25:00+09:00")
        try await recordMorningFull(harness)
        #expect(names(await harness.tick("2026-12-02T11:25:00+09:00")) == ["checked"])
        await harness.dooray.send("7000", in: room, at: "2026-12-02T11:29:30+09:00")
        await harness.runner.hold()
        #expect(names(await harness.tick("2026-12-02T11:30:00+09:00", waitForRun: false)) == ["fullStarted"])

        // 전체 브리핑이 도는 동안 실시간 확인은 아직 옮기지 않은 커서로 같은 요청을 다시 읽어 대기 목록에 넣는다.
        _ = await harness.tick("2026-12-02T11:31:00+09:00", waitForRun: false)
        #expect(harness.watcher.machine.pending == [.chat(roomID: room, messageID: "7000")])
        await harness.runner.release()
        await harness.watcher.waitForRun()
        #expect(harness.watcher.machine.pending.isEmpty)
        #expect(names(await harness.tick("2026-12-02T11:40:00+09:00")) == ["checked"])
        #expect(await harness.runner.inputs.map(\.kind) == [.full])
    }

    @Test func withRealtimeOffTheMorningRunIsCaughtUpAndAnEmptyOneIsStored() async throws {
        let harness = try fullHarness(at: "2026-12-02T10:00:00+09:00")
        harness.isOn = false
        // 업무 시간이지만 오늘 전체 브리핑을 한 번도 돌지 않았다. 앱을 켠 틱에서 09:30을 보충한다.
        #expect(names(await harness.tick("2026-12-02T10:00:00+09:00")) == ["waitingForFull", "fullStarted", "deliveredFull(0)"])
        let stored = try await harness.stored()
        #expect(stored.count == 1)
        #expect(stored[0].kind == .full && stored[0].todos.isEmpty && stored[0].digests.count == 1)
        // 실시간 감시가 꺼져 있으면 틱마다 두레이를 읽지 않는다.
        #expect(names(await harness.tick("2026-12-02T10:01:00+09:00")) == [])
        #expect(await harness.dooray.messengerCalls.count == 1)
        #expect(harness.watcher.nextFullRun(config: harness.config) == at("2026-12-02T11:30:00+09:00"))
    }

    @Test func nothingRunsOutsideWorkHours() async throws {
        let harness = try fullHarness(at: "2026-12-02T19:00:00+09:00")
        #expect(names(await harness.tick("2026-12-02T19:00:00+09:00")) == ["outsideHours"])
        #expect(names(await harness.tick("2026-12-05T11:30:00+09:00")) == [])
        #expect(await harness.runner.inputs.isEmpty)
        #expect(await harness.dooray.messengerCalls.isEmpty)
    }

    @Test func aRestartDoesNotRepeatTodaysFullBriefing() async throws {
        let harness = try fullHarness(at: "2026-12-02T11:30:00+09:00")
        try await recordMorningFull(harness)
        #expect(names(await harness.tick("2026-12-02T11:30:00+09:00")) == ["fullStarted", "deliveredFull(0)"])
        harness.restart()
        #expect(names(await harness.tick("2026-12-02T11:40:00+09:00")) == ["checked"])
        #expect(await harness.runner.inputs.count == 1)
    }

    @Test func aFailedFullRunIsTriedOnceMoreAfterTheRetryDelay() async throws {
        let harness = try fullHarness(at: "2026-12-02T11:30:00+09:00")
        try await recordMorningFull(harness)
        await harness.runner.failNext(.timedOut)
        #expect(names(await harness.tick("2026-12-02T11:30:00+09:00")) == ["fullStarted", "runFailed(0)"])
        #expect(!names(await harness.tick("2026-12-02T11:35:00+09:00")).contains("fullStarted"))
        #expect(names(await harness.tick("2026-12-02T11:40:00+09:00")) == ["fullStarted", "deliveredFull(0)"])
    }

    @Test func runFullNowRunsOutsideTheScheduleAndWorkHoursButNotDuringARun() async throws {
        let harness = try fullHarness(at: "2026-12-02T10:40:00+09:00")
        try await recordMorningFull(harness)
        #expect(names(await harness.tick("2026-12-02T10:40:00+09:00")) == ["checked"])
        harness.now = at("2026-12-02T10:45:00+09:00")
        #expect(await harness.watcher.runFullNow(config: harness.config, sources: harness.dooray))
        await harness.watcher.waitForRun()
        #expect(harness.events.suffix(2).map { names([$0]) } == [["fullStarted"], ["deliveredFull(0)"]])
        #expect(harness.events.contains(.fullStarted(at: at("2026-12-02T10:45:00+09:00"), slot: nil)))

        await harness.runner.hold()
        #expect(await harness.watcher.runFullNow(config: harness.config, sources: harness.dooray))
        #expect(await harness.watcher.runFullNow(config: harness.config, sources: harness.dooray) == false)
        await harness.runner.release()
        await harness.watcher.waitForRun()

        // 사람이 누르는 "지금 브리핑"은 업무 시간이 끝난 뒤에도 실행한다.
        harness.now = at("2026-12-02T19:00:00+09:00")
        #expect(await harness.watcher.runFullNow(config: harness.config, sources: harness.dooray))
        await harness.watcher.waitForRun()
        #expect(harness.events.contains(.fullStarted(at: at("2026-12-02T19:00:00+09:00"), slot: nil)))
        #expect(names([harness.events.last!]) == ["deliveredFull(0)"])
    }
}
