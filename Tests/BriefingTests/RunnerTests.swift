// Author: JunyoungJung · 2026-12-02
import Darwin
import Foundation
import Testing
@testable import Briefing

/// `tools/fake-runner/fake-runner.sh`를 지정 환경 변수로 붙여 `Runner`를 실제 프로세스로 돌리는 테스트.
@Suite struct RunnerTests {
    static let fakeRunner = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "tools/fake-runner/fake-runner.sh").path

    /// 테스트 하나가 쓰는 폴더. `TODOORAY_TEST_SCRATCH`가 있으면 그 아래, 없으면 임시 폴더 아래에
    /// 만들고 테스트가 끝나면 지운다.
    final class Sandbox: Sendable {
        let root: URL
        let log: URL

        init() throws {
            let base = ProcessInfo.processInfo.environment["TODOORAY_TEST_SCRATCH"].map { URL(filePath: $0) }
                ?? FileManager.default.temporaryDirectory
            root = base.appending(path: "runner-tests/\(UUID().uuidString)")
            log = root.appending(path: "log")
            try FileManager.default.createDirectory(at: log, withIntermediateDirectories: true)
        }

        deinit {
            try? FileManager.default.removeItem(at: root)
        }

        func runner(
            _ kind: RunnerKind = .claude, mode: String, loggedIn: Bool = true,
            answer: String = "realtime-basic.json", timeout: Duration = .seconds(20), slackCalls: Int? = nil
        ) -> Runner {
            var environment = [
                "HOME": NSHomeDirectory(),
                "PATH": "/usr/bin:/bin",
                kind.overrideVariable: RunnerTests.fakeRunner,
                "FAKE_RUNNER_MODE": mode,
                "FAKE_RUNNER_ANSWER": RunnerAnswerTests.answers.appending(path: answer).path,
                "FAKE_RUNNER_LOG": log.path,
                "FAKE_RUNNER_LOGGED_IN": loggedIn ? "yes" : "no",
            ]
            if let slackCalls { environment["FAKE_RUNNER_SLACK_CALLS"] = String(slackCalls) }
            return Runner(directory: root.appending(path: "runner"), environment: environment, timeout: timeout)
        }

        /// 호출마다 받은 인자 목록.
        func calls() throws -> [[String]] {
            let text = try String(contentsOf: log.appending(path: "args"), encoding: .utf8)
            return text.components(separatedBy: "--\n").filter { !$0.isEmpty }.map { $0.split(separator: "\n", omittingEmptySubsequences: false).map(String.init).dropLast() }.map(Array.init)
        }
    }

    static let opusMedium = ModelChoice(model: "opus", effort: .medium)

    /// 실행기 출력을 읽는 스레드에서 받은 진행.
    final class ActivityLog: @unchecked Sendable {
        private let lock = NSLock()
        private var received: [RunnerActivity] = []

        func append(_ activity: RunnerActivity) {
            lock.withLock { received.append(activity) }
        }

        var all: [RunnerActivity] { lock.withLock { received } }
    }

    @Test(arguments: [RunnerKind.claude, RunnerKind.codex])
    func reportsSlackCallsAndAnalysisWhileRunning(_ kind: RunnerKind) async throws {
        let sandbox = try Sandbox()
        let log = ActivityLog()
        let result = await sandbox.runner(kind, mode: "success", slackCalls: 2)
            .run(kind: kind, input: try RunnerAnswerTests.basicInput(), settings: .runnerDefault) { log.append($0) }
        #expect(result.failure == nil)
        #expect(log.all == [.readSlack, .readSlack, .analyzing])
    }

    @Test func codexModelListFollowsPagesAndKeepsVisibleModelNames() async throws {
        let sandbox = try Sandbox()
        let runner = sandbox.runner(.codex, mode: "success", timeout: .seconds(5))
        #expect(await runner.codexModels() == ["model-a", "model-b"])
    }

    @Test func codexModelListReportsARequestFailure() async throws {
        let sandbox = try Sandbox()
        let runner = sandbox.runner(.codex, mode: "catalog-error", timeout: .seconds(5))
        #expect(await runner.codexModels() == nil)
    }

    @Test(arguments: [RunnerKind.claude, RunnerKind.codex])
    func decodesASuccessfulAnswer(_ kind: RunnerKind) async throws {
        let sandbox = try Sandbox()
        let input = try RunnerAnswerTests.basicInput()
        let report = try await sandbox.runner(kind, mode: "success").run(kind: kind, input: input, settings: Self.opusMedium).get()

        #expect(report.briefing.runner == kind.name)
        #expect(report.briefing.todos.count == 6)
        #expect(report.droppedRefs == ["task:777", "mail:10:31", "nonsense"])
        #expect(report.droppedDueAts == ["2026-12-04 18:00"])
        #expect(report.usedRunnerDefault == false)
        #expect(report.costUSD == (kind.name == .claude ? 0.25 : nil))

        // 수집 결과는 인자가 아니라 표준 입력으로 갔다.
        let stdin = try String(contentsOf: sandbox.log.appending(path: "stdin"), encoding: .utf8)
        #expect(stdin.contains("# 공통 규칙"))
        #expect(stdin.contains(#""ref":"chat:502:7103""#))
        let arguments = try #require(sandbox.calls().first)
        #expect(!arguments.contains { $0.contains("chat:502") })
        // Codex의 답 파일은 실행 뒤 지운다.
        let answers = try FileManager.default.contentsOfDirectory(atPath: sandbox.root.appending(path: "runner/answers").path)
        #expect(answers.isEmpty)
    }

    @Test(arguments: [RunnerKind.claude, RunnerKind.codex])
    func reportsAnEmptyAnswer(_ kind: RunnerKind) async throws {
        let sandbox = try Sandbox()
        let result = await sandbox.runner(kind, mode: "empty").run(kind: kind, input: try RunnerAnswerTests.basicInput(), settings: .runnerDefault)
        #expect(result.failure == .emptyAnswer)
    }

    @Test(arguments: [RunnerKind.claude, RunnerKind.codex])
    func reportsAnAnswerThatBreaksTheSchema(_ kind: RunnerKind) async throws {
        let sandbox = try Sandbox()
        let result = await sandbox.runner(kind, mode: "invalid").run(kind: kind, input: try RunnerAnswerTests.basicInput(), settings: .runnerDefault)
        #expect(result.failure == .invalidAnswer("answer.todos has the wrong type"))
    }

    @Test func timeoutKillsTheRunnerAndItsChildren() async throws {
        let sandbox = try Sandbox()
        let started = ContinuousClock.now
        let result = await sandbox.runner(mode: "sleep", timeout: .milliseconds(800))
            .run(kind: .claude, input: try RunnerAnswerTests.basicInput(), settings: .runnerDefault)
        #expect(result.failure == .timedOut)
        #expect(ContinuousClock.now - started < .seconds(10))
        try await expectGone(childOf: sandbox)
    }

    @Test func cancellingTheTaskKillsTheRunner() async throws {
        let sandbox = try Sandbox()
        let input = try RunnerAnswerTests.basicInput()
        let runner = sandbox.runner(mode: "sleep")
        let task = Task { await runner.run(kind: .claude, input: input, settings: .runnerDefault) }
        try await waitForFile(sandbox.log.appending(path: "child.pid"))
        task.cancel()
        #expect(await task.value.failure == .cancelled)
        try await expectGone(childOf: sandbox)
    }

    @Test(arguments: [RunnerKind.claude, RunnerKind.codex])
    func fastFailureRetriesWithoutModelOrEffort(_ kind: RunnerKind) async throws {
        let sandbox = try Sandbox()
        let report = try await sandbox.runner(kind, mode: "fallback")
            .run(kind: kind, input: try RunnerAnswerTests.basicInput(), settings: Self.opusMedium).get()
        #expect(report.usedRunnerDefault)
        let calls = try sandbox.calls()
        #expect(calls.count == 2)
        let modelFlags: Set<String> = ["--model", "-m", "--effort", #"model_reasoning_effort="medium""#]
        #expect(calls[0].contains { modelFlags.contains($0) })
        #expect(!calls[1].contains { modelFlags.contains($0) })
    }

    @Test func noRetryWhenNothingWasChosen() async throws {
        let sandbox = try Sandbox()
        let result = await sandbox.runner(mode: "fail").run(kind: .claude, input: try RunnerAnswerTests.basicInput(), settings: .runnerDefault)
        #expect(result.failure == .failed(exitCode: 3))
        #expect(try sandbox.calls().count == 1)
    }

    @Test func noRetryAfterASlowFailure() async throws {
        let sandbox = try Sandbox()
        let runner = Runner(
            directory: sandbox.root, environment: sandbox.runner(mode: "fail").environment,
            fastFailure: .zero
        )
        let result = await runner.run(kind: .claude, input: try RunnerAnswerTests.basicInput(), settings: Self.opusMedium)
        #expect(result.failure == .failed(exitCode: 3))
        #expect(try sandbox.calls().count == 1)
    }

    @Test(arguments: [RunnerKind.claude, RunnerKind.codex])
    func failureWhileLoggedOutReadsAsNotLoggedIn(_ kind: RunnerKind) async throws {
        let sandbox = try Sandbox()
        let result = await sandbox.runner(kind, mode: "fail", loggedIn: false)
            .run(kind: kind, input: try RunnerAnswerTests.basicInput(), settings: .runnerDefault)
        #expect(result.failure == .notLoggedIn)
    }

    @Test func missingExecutableIsNotInstalled() async throws {
        let sandbox = try Sandbox()
        let runner = Runner(directory: sandbox.root, environment: ["HOME": NSHomeDirectory(), "TODOORAY_CLAUDE": sandbox.root.appending(path: "nowhere/claude").path])
        #expect(await runner.run(kind: .claude, input: try RunnerAnswerTests.basicInput(), settings: .runnerDefault).failure == .notInstalled)
        #expect(await runner.loginStatus(.claude) == .notInstalled)
    }

    @Test func fullBriefingSendsItsInstructionsAndTheReportedMarks() async throws {
        let base = try RunnerAnswerTests.basicInput()
        let full = BriefingInput(
            kind: .full, now: base.now, timeZone: base.timeZone, context: base.context, messenger: base.messenger, tasks: base.tasks,
            slack: nil, reported: [.chat(roomID: "501", messageID: "7001")]
        )
        let sandbox = try Sandbox()
        let result = await sandbox.runner(mode: "success").run(kind: .claude, input: full, settings: .runnerDefault)
        #expect(result.failure == nil)
        #expect(try result.get().briefing.kind == .full)
        let stdin = try String(contentsOf: sandbox.log.appending(path: "stdin"), encoding: .utf8)
        #expect(stdin.contains("# 오늘 전체 브리핑"))
        #expect(stdin.contains(#""kind":"full""#))
        #expect(stdin.components(separatedBy: #""reported":true"#).count == 2)
    }

    // MARK: - 로그인 상태

    @Test func readsLoginStatusWithoutAccountDetails() async throws {
        let sandbox = try Sandbox()
        #expect(await sandbox.runner(.claude, mode: "success").loginStatus(.claude) == .loggedIn(plan: "pro"))
        #expect(await sandbox.runner(.codex, mode: "success").loginStatus(.codex) == .loggedIn(plan: "ChatGPT"))
        #expect(await sandbox.runner(.claude, mode: "success", loggedIn: false).loginStatus(.claude) == .loggedOut)
        #expect(await sandbox.runner(.codex, mode: "success", loggedIn: false).loginStatus(.codex) == .loggedOut)
    }

    @Test func codexAPIKeyLoginKeepsOnlyTheMethod() {
        let line = Data("Logged in using an API key - sk-proj-***ABCDE\n".utf8)
        #expect(RunnerKind.codex.readLogin(0, Data(), line) == .loggedIn(plan: "API key"))
        #expect(RunnerKind.claude.readLogin(0, Data("not json".utf8), Data()) == .unknown)
    }

    // MARK: - 명령줄

    static func request(model: String = "", effort: Effort = .runnerDefault, slack: Bool) -> RunnerKind.CommandRequest {
        RunnerKind.CommandRequest(
            model: model, effort: effort, schemaText: "{}", schemaFile: URL(filePath: "/s/briefing.json"),
            answerFile: URL(filePath: "/a/answer.json"), readsSlack: slack
        )
    }

    @Test func claudeCommandLine() {
        let withSlack = RunnerKind.claude.arguments(Self.request(model: "opus", effort: .medium, slack: true))
        #expect(withSlack == [
            "-p", "--no-session-persistence", "--output-format", "stream-json", "--verbose", "--json-schema", "{}",
            "--permission-mode", "dontAsk",
            "--settings", #"{"disableAllHooks":true,"allowedMcpServers":[{"serverUrl":"https://*"}]}"#,
            "--disable-slash-commands",
            "--allowedTools", RunnerKind.slackReadTools.joined(separator: ","),
            "--model", "opus", "--effort", "medium",
        ])
        #expect(RunnerKind.slackReadTools.allSatisfy { $0.contains("_read_") || $0.contains("_search_") || $0.contains("_list_") })

        let withoutSlack = RunnerKind.claude.arguments(Self.request(slack: false))
        #expect(withoutSlack.suffix(1) == ["--strict-mcp-config"])
        #expect(!withoutSlack.contains("--allowedTools"))
    }

    @Test func codexCommandLine() {
        #expect(RunnerKind.codex.arguments(Self.request(model: "gpt-x", effort: .high, slack: true)) == [
            "exec", "--json", "--ephemeral", "--skip-git-repo-check", "-s", "read-only", "-c", #"approval_policy="never""#,
            "--output-schema", "/s/briefing.json", "-o", "/a/answer.json",
            "-m", "gpt-x", "-c", #"model_reasoning_effort="high""#, "-",
        ])
        #expect(RunnerKind.codex.arguments(Self.request(slack: false)).suffix(3) == ["-o", "/a/answer.json", "-"])
    }

    // MARK: - 실행 파일 찾기

    @Test func findsTheExecutableInOrder() throws {
        let sandbox = try Sandbox()
        func makeExecutable(_ relative: String) throws -> String {
            let url = sandbox.root.appending(path: relative)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: url.path, contents: Data("#!/bin/sh\n".utf8), attributes: [.posixPermissions: 0o755])
            return url.path
        }
        let home = sandbox.root.path
        let onPath = try makeExecutable("path/claude")
        let kind = RunnerKind.claude

        // PATH에만 있으면 PATH의 것.
        #expect(kind.executable(environment: ["PATH": sandbox.root.appending(path: "path").path], home: home) == onPath)
        // 우선 위치(~/.local/bin)가 있으면 PATH보다 먼저.
        let preferred = try makeExecutable(".local/bin/claude")
        #expect(kind.executable(environment: ["PATH": sandbox.root.appending(path: "path").path], home: home) == preferred)
        // 지정 환경 변수가 있으면 그것만 본다. 실행할 수 없으면 다른 것을 고르지 않는다.
        #expect(kind.executable(environment: ["TODOORAY_CLAUDE": onPath], home: home) == onPath)
        #expect(kind.executable(environment: ["TODOORAY_CLAUDE": home + "/missing", "PATH": sandbox.root.appending(path: "path").path], home: home) == nil)
    }

    @Test func childEnvironmentDropsClaudeSessionMarkers() {
        let runner = Runner(directory: URL(filePath: "/x"), environment: [
            "HOME": "/h", "PATH": "/usr/bin", "CLAUDECODE": "1", "CLAUDE_CODE_ENTRYPOINT": "cli", "CLAUDE_CONFIG_DIR": "/c",
        ])
        let child = runner.childEnvironment(executable: "/opt/tools/bin/codex")
        #expect(child["CLAUDECODE"] == nil)
        #expect(child["CLAUDE_CODE_ENTRYPOINT"] == nil)
        #expect(child["CLAUDE_CONFIG_DIR"] == "/c")
        #expect(child["PATH"]?.hasPrefix("/opt/tools/bin:/usr/bin:/opt/homebrew/bin") == true)
    }

    // MARK: - 도우미

    private func waitForFile(_ url: URL) async throws {
        for _ in 0..<100 where !FileManager.default.fileExists(atPath: url.path) {
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    /// 가짜 실행기가 띄운 `sleep` 자식이 사라졌는지 확인한다. 고아가 된 자식은 launchd가 거두므로 잠깐 기다린다.
    private func expectGone(childOf sandbox: Sandbox) async throws {
        let text = try String(contentsOf: sandbox.log.appending(path: "child.pid"), encoding: .utf8)
        let pid = try #require(pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)))
        var alive = true
        for _ in 0..<40 {
            alive = kill(pid, 0) == 0
            if !alive { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(!alive, "자식 프로세스 \(pid)가 아직 살아 있다")
    }
}

extension Result {
    var failure: Failure? {
        if case .failure(let failure) = self { failure } else { nil }
    }
}
