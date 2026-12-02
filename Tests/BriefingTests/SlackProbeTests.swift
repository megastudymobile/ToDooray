// Author: JunyoungJung · 2026-12-02
import Foundation
import Testing
@testable import Briefing

@Suite struct SlackProbeTests {
    static let checkedAt = at("2026-12-02T14:02:00+09:00")

    private func status(_ name: String, runner: RunnerName = .claude) throws -> SlackStatus {
        let data = try Data(contentsOf: RunnerAnswerTests.answers.appending(path: name))
        return SlackProbe.status(answer: data, runner: runner, checkedAt: Self.checkedAt)
    }

    @Test func eachConnectorAnswerMapsToAStatus() throws {
        #expect(try status("slack-probe-connected.json") == .connected(workspace: "example", channelCount: 15, checkedAt: Self.checkedAt))
        #expect(try status("slack-probe-needs-auth.json") == .needsAuth(checkedAt: Self.checkedAt))
        #expect(try status("slack-probe-unavailable.json", runner: .codex) == .unsupported(.codex))
        // 실행기가 쓴 이유 글은 보여 주지 않는다.
        #expect(try status("slack-probe-failed.json") == .failed(reason: "Slack 도구 호출이 실패함"))
    }

    @Test func blankWorkspaceAndNegativeCountsAreDropped() {
        let answer = Data(#"{"connector": "available", "workspace": "  ", "channelCount": -1, "tools": [], "reason": null}"#.utf8)
        #expect(SlackProbe.status(answer: answer, runner: .claude, checkedAt: Self.checkedAt)
            == .connected(workspace: nil, channelCount: nil, checkedAt: Self.checkedAt))
    }

    @Test(arguments: [
        #"{"connector": "maybe", "workspace": null, "channelCount": null, "tools": [], "reason": null}"#,
        #"{"todos": []}"#,
        "not json",
    ])
    func unreadableAnswersAreFailures(_ text: String) {
        #expect(SlackProbe.status(answer: Data(text.utf8), runner: .claude, checkedAt: Self.checkedAt) == .failed(reason: "답을 읽지 못함"))
    }

    @Test func theWorkspaceIsAddedOnlyWhenSet() {
        #expect(SlackProbe.standardInput(instructions: "지시", workspace: " ") == Data("지시".utf8))
        let text = String(decoding: SlackProbe.standardInput(instructions: "지시", workspace: " example "), as: UTF8.self)
        #expect(text.hasSuffix("확인할 워크스페이스: example\n"))
    }

    @Test(arguments: [RunnerKind.claude, RunnerKind.codex])
    func runsTheRunnerWithTheSlackReadCommandLine(_ kind: RunnerKind) async throws {
        let sandbox = try RunnerTests.Sandbox()
        let runner = sandbox.runner(kind, mode: "success", answer: "slack-probe-connected.json")
        let status = await SlackProbe.check(
            runner: runner, kind: kind, workspace: "example", settings: .runnerDefault, now: { Self.checkedAt }
        )
        #expect(status == .connected(workspace: "example", channelCount: 15, checkedAt: Self.checkedAt))

        let stdin = try String(contentsOf: sandbox.log.appending(path: "stdin"), encoding: .utf8)
        #expect(stdin.contains("# Slack 연결 확인"))
        #expect(stdin.contains("확인할 워크스페이스: example"))
        #expect(!stdin.contains("# 공통 규칙"))
        let arguments = try #require(sandbox.calls().first)
        if kind.name == .claude {
            // 브리핑과 같은 Slack 읽기 도구만 허용한다.
            let allowed = try #require(arguments.firstIndex(of: "--allowedTools"))
            #expect(arguments[allowed + 1] == RunnerKind.slackReadTools.joined(separator: ","))
            #expect(!arguments.contains("--strict-mcp-config"))
            #expect(arguments.contains { $0.contains(#""channelCount""#) })
        } else {
            let schema = try #require(arguments.firstIndex(of: "--output-schema"))
            #expect(arguments[schema + 1].hasSuffix("slack-probe.json"))
            #expect(arguments.contains("read-only"))
        }
    }

    @Test func runnerFailuresBecomeShortReasons() async throws {
        let sandbox = try RunnerTests.Sandbox()
        let failing = await SlackProbe.check(
            runner: sandbox.runner(.claude, mode: "fail"), kind: .claude, workspace: "", settings: .runnerDefault
        )
        #expect(failing == .failed(reason: "실행기가 실패함 (코드 3)"))

        let loggedOut = await SlackProbe.check(
            runner: sandbox.runner(.codex, mode: "fail", loggedIn: false), kind: .codex, workspace: "", settings: .runnerDefault
        )
        #expect(loggedOut == .failed(reason: "실행기에 로그인하지 않음"))

        let empty = await SlackProbe.check(
            runner: sandbox.runner(.claude, mode: "empty"), kind: .claude, workspace: "", settings: .runnerDefault
        )
        #expect(empty == .failed(reason: "답을 읽지 못함"))

        let missing = Runner(
            directory: sandbox.root.appending(path: "runner"),
            environment: ["HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin", "TODOORAY_CLAUDE": "/nonexistent/claude"]
        )
        let notInstalled = await SlackProbe.check(runner: missing, kind: .claude, workspace: "", settings: .runnerDefault)
        #expect(notInstalled == .failed(reason: "실행기를 찾지 못함"))
    }
}
