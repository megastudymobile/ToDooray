// Author: JunyoungJung · 2026-12-02
import DooraySync
import Foundation
import Testing
@testable import Briefing

// 오늘 전체 브리핑이 메일을 함께 읽는지 확인한다. `WatchHarness`와 `FakeMail`을 같이 쓴다.
// 2026-12-02는 수요일이고 전체 브리핑은 09:30, 11:30, 13:30, 15:30, 17:30, 직전 근무일 퇴근은
// 2026-12-01 18:30이다.

@MainActor
private func fullHarness(at start: String, mail: FakeMail?) async throws -> WatchHarness {
    let harness = try WatchHarness(at: start)
    harness.fullOn = true
    harness.watcher.mailSource = mail
    // 오늘 09:30 전체 브리핑은 이미 돈 것으로 기록해, 테스트가 11:30 슬롯부터 보게 한다.
    try await harness.store.append(Briefing(kind: .full, createdAt: at("2026-12-02T09:36:00+09:00"), runner: .claude, todos: [], coverage: Coverage()))
    return harness
}

private func mailRef(_ uid: String) -> ItemRef {
    .mail(uidValidity: "77", uid: uid)
}

@MainActor
@Suite struct WatcherFullMailTests {
    @Test func theFullInputIncludesMailSinceThePreviousWorkEndAndMarksWhatWasReported() async throws {
        let mail = FakeMail()
        let harness = try await fullHarness(at: "2026-12-02T11:30:00+09:00", mail: mail)
        // 아침 실시간 브리핑이 알린 메일.
        try await harness.store.append(Briefing(
            kind: .realtime, createdAt: at("2026-12-02T09:40:00+09:00"), runner: .claude,
            todos: [Todo(refs: [mailRef("5")], title: "검토", nextAction: "회신", place: "박팀장", receivedAt: at("2026-12-02T09:35:00+09:00"))!],
            coverage: Coverage()
        ))
        await mail.receive("4", at: "2026-12-01T18:00:00+09:00")
        await mail.receive("5", at: "2026-12-02T09:35:00+09:00")
        await mail.receive("6", at: "2026-12-02T11:10:00+09:00")

        #expect(names(await harness.tick("2026-12-02T11:30:00+09:00")) == ["fullStarted", "deliveredFull(2)"])

        // 메일은 업무처럼 직전 근무일 퇴근 시각부터 읽는다. 실시간 감시할 곳에 메일이 없어도 읽는다.
        let calls = await mail.calls
        #expect(calls.count == 1)
        #expect(calls.first?.since == at("2026-12-01T18:30:00+09:00"))
        #expect(calls.first?.now == at("2026-12-02T11:30:00+09:00"))
        let input = try #require(await harness.runner.inputs.first)
        #expect(input.kind == .full)
        #expect(input.mail?.messages.map(\.uid) == ["6", "5"])
        #expect(input.mail?.messages.first?.body?.text == "기획서 3장을 금요일까지 검토해 주세요.")
        #expect(input.reported == [mailRef("5")])
        #expect(String(decoding: try input.json(), as: UTF8.self).components(separatedBy: #""reported":true"#).count == 2)

        // 성공하면 메일 커서도 전체 브리핑이 읽은 시각까지 옮긴다.
        #expect(harness.watcher.saved.mailCheckedAt == at("2026-12-02T11:30:00+09:00"))
        let stored = try await harness.stored()
        #expect(stored.last?.coverage.unavailable[.mail] == nil)
    }

    @Test func aMailFailureIsRecordedAndDoesNotStopTheFullRun() async throws {
        let mail = FakeMail()
        let harness = try await fullHarness(at: "2026-12-02T11:30:00+09:00", mail: mail)
        await harness.dooray.send("7000", in: "201", at: "2026-12-02T11:00:00+09:00")
        await mail.receive("6", at: "2026-12-02T11:10:00+09:00")
        await mail.failNextScan(with: .unreachable)

        #expect(names(await harness.tick("2026-12-02T11:30:00+09:00")) == ["fullStarted", "deliveredFull(1)"])

        let input = try #require(await harness.runner.inputs.first)
        #expect(input.mail == nil)
        #expect(input.messenger?.messages.map(\.id) == ["7000"])
        let full = try #require(try await harness.stored().last)
        #expect(full.kind == .full)
        #expect(full.coverage.unavailable[.mail] == "메일 서버에 연결하지 못함")
        // 메일 커서는 그대로 두고, 일정은 성공으로 친다.
        #expect(harness.watcher.saved.mailCheckedAt == nil)
        #expect(harness.watcher.saved.chatCheckedAt == at("2026-12-02T11:30:00+09:00"))
        #expect(harness.watcher.nextFullRun(config: harness.config) == at("2026-12-02T13:30:00+09:00"))
        #expect(!names(await harness.tick("2026-12-02T11:40:00+09:00")).contains("fullStarted"))
    }

    @Test func realtimeDoesNotRepeatAMailTheFullRunReported() async throws {
        let mail = FakeMail()
        let harness = try await fullHarness(at: "2026-12-02T11:20:00+09:00", mail: mail)
        harness.settings.realtime.sources = [.mail]
        // 처음 확인은 메일 기준 시각만 잡는다.
        #expect(names(await harness.tick("2026-12-02T11:20:00+09:00")) == ["checked"])
        #expect(harness.watcher.saved.mailCheckedAt == at("2026-12-02T11:20:00+09:00"))

        // 11:30에는 실시간 메일 확인과 전체 브리핑 차례가 겹친다. 전체 브리핑이 먼저 읽고 알린다.
        await mail.receive("8", at: "2026-12-02T11:29:30+09:00")
        #expect(names(await harness.tick("2026-12-02T11:30:00+09:00")) == ["fullStarted", "deliveredFull(1)"])
        #expect(harness.watcher.saved.mailCheckedAt == at("2026-12-02T11:30:00+09:00"))

        // 다음 실시간 확인은 2분 앞(11:28)부터 다시 읽어 같은 메일을 보지만 다시 알리지 않는다.
        #expect(names(await harness.tick("2026-12-02T11:40:00+09:00")) == ["checked"])
        #expect(await mail.calls.last?.since == at("2026-12-02T11:28:00+09:00"))
        #expect(await harness.runner.inputs.map(\.kind) == [.full])

        // 그 뒤에 온 메일은 실시간 브리핑으로 알린다.
        await mail.receive("9", at: "2026-12-02T11:45:00+09:00")
        #expect(names(await harness.tick("2026-12-02T11:50:00+09:00")) == ["detected(1)", "runStarted(1)", "delivered(1)"])
        let realtime = try #require(await harness.runner.inputs.last)
        #expect(realtime.kind == .realtime)
        #expect(realtime.mail?.messages.map(\.uid) == ["9"])
    }

    @Test func theFullInputHasNoMailWithoutAnAccount() async throws {
        let harness = try await fullHarness(at: "2026-12-02T11:30:00+09:00", mail: nil)
        #expect(names(await harness.tick("2026-12-02T11:30:00+09:00")) == ["fullStarted", "deliveredFull(0)"])

        let input = try #require(await harness.runner.inputs.first)
        #expect(input.mail == nil)
        #expect(!String(decoding: try input.json(), as: UTF8.self).contains(#""mail":{"#))
        #expect(harness.watcher.saved.mailCheckedAt == nil)
        let full = try #require(try await harness.stored().last)
        #expect(full.coverage.unavailable[.mail] == nil)
    }
}
