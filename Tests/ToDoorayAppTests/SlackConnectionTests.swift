// Author: JunyoungJung · 2026-12-02
import Briefing
import Foundation
import Testing
@testable import ToDoorayApp

private func slackBriefing(_ runner: RunnerName, at time: String, read: Bool) -> Briefing {
    Briefing(
        kind: .full, createdAt: at(time), runner: runner, todos: [],
        coverage: read ? Coverage(checked: [.slack: 4]) : Coverage(checked: [.chat: 2], unavailable: [.slack: "인증이 필요합니다."])
    )
}

@MainActor
@Suite struct SlackConnectionTests {
    @Test func checkKeepsTheLastProbeResultPerRunner() async {
        let checkedAt = at("2026-12-02T14:02:00+09:00")
        let asked = Asked()
        let slack = SlackConnection(probe: { runner, workspace, choice in
            await asked.add("\(runner.rawValue) \(workspace) \(choice.model) \(choice.effort.rawValue)")
            return runner == .claude ? .connected(workspace: "example", channelCount: 3, checkedAt: checkedAt) : .unsupported(.codex)
        })
        var settings = BriefingSettings()
        settings.slack.workspace = "example"
        #expect(slack.status(.claude) == nil)

        let task = slack.check(.claude, settings: settings)
        #expect(slack.checking == [.claude])
        // 확인하는 중에 다시 누르면 같은 확인을 기다린다.
        #expect(slack.check(.claude, settings: settings) == task)
        await task.value
        await slack.check(.codex, settings: settings).value

        #expect(slack.checking.isEmpty)
        #expect(slack.status(.claude) == .connected(workspace: "example", channelCount: 3, checkedAt: checkedAt))
        #expect(slack.status(.codex) == .unsupported(.codex))
        // 브리핑과 같은 모델을 낮은 추론 강도로 쓴다.
        #expect(await asked.calls == ["claude example opus low", "codex example  low"])
    }

    @Test func aBriefingThatCouldNotReadSlackMeansNeedsAuth() {
        let slack = SlackConnection(probe: { _, _, _ in .failed(reason: "unused") })
        slack.note([
            slackBriefing(.claude, at: "2026-12-02T10:00:00+09:00", read: true),
            slackBriefing(.claude, at: "2026-12-02T12:00:00+09:00", read: false),
            slackBriefing(.codex, at: "2026-12-02T12:00:00+09:00", read: false),
            slackBriefing(.codex, at: "2026-12-02T13:00:00+09:00", read: true),
        ])
        #expect(slack.status(.claude) == .needsAuth(checkedAt: at("2026-12-02T12:00:00+09:00")))
        // 마지막 Codex 브리핑은 Slack을 읽었다.
        #expect(slack.status(.codex) == nil)
    }

    @Test func aNewerProbeWinsOverAnOlderBriefing() async {
        let probeTime = at("2026-12-02T14:00:00+09:00")
        let slack = SlackConnection(probe: { _, _, _ in .connected(workspace: nil, channelCount: nil, checkedAt: probeTime) })
        await slack.check(.claude, settings: BriefingSettings()).value

        slack.note([slackBriefing(.claude, at: "2026-12-02T12:00:00+09:00", read: false)])
        #expect(slack.status(.claude) == .connected(workspace: nil, channelCount: nil, checkedAt: probeTime))

        slack.note([slackBriefing(.claude, at: "2026-12-02T15:00:00+09:00", read: false)])
        #expect(slack.status(.claude) == .needsAuth(checkedAt: at("2026-12-02T15:00:00+09:00")))
    }

    @Test func noConnectorOrAFailedCheckIsNotOverwrittenByABriefing() async {
        let slack = SlackConnection(probe: { runner, _, _ in runner == .claude ? .unsupported(.claude) : .failed(reason: "시간 안에 끝나지 않음") })
        await slack.check(.claude, settings: BriefingSettings()).value
        await slack.check(.codex, settings: BriefingSettings()).value
        slack.note([
            slackBriefing(.claude, at: "2026-12-02T15:00:00+09:00", read: false),
            slackBriefing(.codex, at: "2026-12-02T15:00:00+09:00", read: false),
        ])
        #expect(slack.status(.claude) == .unsupported(.claude))
        #expect(slack.status(.codex) == .failed(reason: "시간 안에 끝나지 않음"))
    }

    @Test func refreshReadsTheBriefingsItIsGiven() async {
        let slack = SlackConnection(
            probe: { _, _, _ in .failed(reason: "unused") },
            loadBriefings: { [slackBriefing(.codex, at: "2026-12-02T09:00:00+09:00", read: false)] }
        )
        await slack.refreshFromBriefings()
        #expect(slack.status(.codex) == .needsAuth(checkedAt: at("2026-12-02T09:00:00+09:00")))
    }
}

@Suite struct ConnectionTextTests {
    private let seoulZone = TimeZone(identifier: "Asia/Seoul")!

    @Test func summaryBadges() {
        #expect(ConnectionText.dooray(.needsSetup) == .init(label: "설정 필요", settled: false))
        #expect(ConnectionText.dooray(.authFailed) == .init(label: "인증 실패", settled: false))
        #expect(ConnectionText.mail(hasAccount: false, enabled: true, status: nil, checking: false) == .init(label: "설정 필요", settled: false))
        let on = SlackSettings()
        #expect(ConnectionText.slackSummary(on, status: nil, checking: false) == .init(label: "확인 전", settled: false))
        #expect(ConnectionText.slackSummary(on, status: nil, checking: true) == .init(label: "확인 중", settled: true))
        #expect(ConnectionText.slackSummary(on, status: .needsAuth(checkedAt: Date()), checking: false) == .init(label: "인증 필요", settled: false))
        #expect(ConnectionText.slackSummary(on, status: .unsupported(.codex), checking: false) == .init(label: "연결 없음", settled: false))
        let connected = SlackStatus.connected(workspace: nil, channelCount: nil, checkedAt: Date())
        #expect(ConnectionText.slackSummary(on, status: connected, checking: false) == .init(label: "연결됨", settled: true))
        #expect(ConnectionText.slackSummary(SlackSettings(enabled: false), status: connected, checking: false) == .init(label: "사용 안 함", settled: true))
    }

    @Test func runnerDetails() {
        let checkedAt = at("2026-12-02T14:02:00+09:00")
        #expect(ConnectionText.slackDetail(.connected(workspace: "example", channelCount: 15, checkedAt: checkedAt), inUse: true, timeZone: seoulZone)
            == "14:02 확인 · example · 채널 15개 · 사용 중")
        #expect(ConnectionText.slackDetail(.needsAuth(checkedAt: checkedAt), inUse: false, timeZone: seoulZone) == "14:02 확인")
        #expect(ConnectionText.slackDetail(.unsupported(.codex), inUse: false) == "Codex 계정에 Slack 연결이 없음")
        #expect(ConnectionText.slackDetail(.failed(reason: "실행기를 찾지 못함"), inUse: true) == "실행기를 찾지 못함 · 사용 중")
        #expect(ConnectionText.slackDetail(nil, inUse: false) == "")
    }
}

/// 테스트의 가짜 실행기가 받은 요청.
private actor Asked {
    private(set) var calls: [String] = []
    func add(_ call: String) { calls.append(call) }
}
