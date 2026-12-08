// Author: JunyoungJung · 2026-12-02
import Foundation

/// 실행에 쓸 모델과 추론 강도. 빈 모델과 `runnerDefault`는 옵션을 넘기지 않아 사용자의 기본값으로 돈다.
public struct ModelChoice: Hashable, Sendable {
    public static let runnerDefault = ModelChoice(model: "", effort: .runnerDefault)

    public var model: String
    public var effort: Effort

    public init(model: String, effort: Effort) {
        self.model = model
        self.effort = effort
    }

    var isRunnerDefault: Bool { model.isEmpty && effort == .runnerDefault }
}

/// 실행이 브리핑을 내지 못한 이유. 설정 창과 브리핑 탭이 그대로 보여 줄 수 있는 단위다.
public enum RunFailure: Error, Hashable, Sendable {
    case notInstalled
    case notLoggedIn
    case timedOut
    /// 실행기가 이 코드로 끝났다. 128 + n은 시그널 n으로 끝난 것이고, -1은 작업 폴더를 만들지 못해
    /// 아무것도 실행하지 않은 것이다.
    case failed(exitCode: Int32)
    case emptyAnswer
    /// 답이 스키마에 맞지 않는다. 설명에는 위치만 담고 값은 담지 않는다.
    case invalidAnswer(String)
    /// 앱 번들에 이 브리핑 종류의 지시문이 없다.
    case missingInstructions
    /// 실행하던 작업이 취소되어 실행기를 멈췄다.
    case cancelled
}

/// 브리핑과 실행 경과.
public struct RunReport: Hashable, Sendable {
    public let briefing: Briefing
    /// 고른 모델이나 추론 강도가 바로 실패해 실행기 기본값으로 다시 돌려 얻은 브리핑이다. 사용자가
    /// 다시 골라야 한다.
    public let usedRunnerDefault: Bool
    /// 답에 있었지만 입력에 없던 참조. 브리핑에는 넣지 않았다.
    public let droppedRefs: [String]
    /// 답에 있었지만 형식이 틀려 버린 기한 시각(`dueAt`). 그 할 일은 기한 시각 없이 남는다.
    public let droppedDueAts: [String]
    /// 브리핑을 낸 실행에 걸린 시간(초).
    public let seconds: Double
    /// 실행기가 알려 준 비용(달러). 알려 주는 실행기(Claude)만 있다.
    public let costUSD: Double?
    /// 메모리에 보태자는 제안. 오늘 전체 브리핑에만 있고, 실시간 브리핑은 늘 nil이다. 앱이
    /// `Memory.learning`의 규칙으로 확인한 뒤 보탠다.
    public let memory: MemorySuggestion?

    public init(
        briefing: Briefing, usedRunnerDefault: Bool = false, droppedRefs: [String] = [], droppedDueAts: [String] = [],
        seconds: Double = 0, costUSD: Double? = nil, memory: MemorySuggestion? = nil
    ) {
        self.briefing = briefing
        self.usedRunnerDefault = usedRunnerDefault
        self.droppedRefs = droppedRefs
        self.droppedDueAts = droppedDueAts
        self.seconds = seconds
        self.costUSD = costUSD
        self.memory = memory
    }
}

/// 전체 브리핑이 낸 메모리 제안.
public enum MemorySuggestion: Hashable, Sendable {
    case proposal(MemoryProposal)
    /// 답의 `memory`가 스키마에 맞지 않았다.
    case unreadable
}

/// 사용자 계정의 `claude`나 `codex`로 브리핑을 실행한다.
///
///     let runner = Runner(directory: try Runner.applicationSupportDirectory())
///     switch await runner.run(kind: .claude, input: input, settings: ModelChoice(model: "opus", effort: .medium)) {
///     case .success(let report): store(report.briefing)
///     case .failure(let failure): show(failure)
///     }
///
/// 실행마다 빈 작업 폴더에서 시작해 표준 입력으로 프롬프트를 읽고, 자기 프로세스 그룹에서 돈다.
/// 시간 초과나 작업 취소 때 실행기와 그 자식 프로세스를 함께 끝낸다.
public struct Runner: Sendable {
    /// 기존 감시와 같은 10분.
    public static let standardTimeout: Duration = .seconds(600)
    /// 실행기가 받지 못하는 모델·추론 강도는 몇 초 안에 실패한다(2026-12-02 확인: 없는 모델 3.4초,
    /// 모르는 옵션 0.2초). 이보다 빨리 실패했을 때만 기본값으로 다시 돌려, 오래 돌다 실패한 실행을
    /// 되풀이하지 않는다.
    public static let standardFastFailure: Duration = .seconds(30)

    /// 실행기의 작업 폴더 `work/`와 Codex가 답을 쓰는 `answers/`가 들어 있는 폴더.
    let directory: URL
    let environment: [String: String]
    let home: String
    let timeout: Duration
    let fastFailure: Duration

    public init(
        directory: URL,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        timeout: Duration = Runner.standardTimeout,
        fastFailure: Duration = Runner.standardFastFailure
    ) {
        self.directory = directory
        self.environment = environment
        self.home = environment["HOME"] ?? NSHomeDirectory()
        self.timeout = timeout
        self.fastFailure = fastFailure
    }

    /// `~/Library/Application Support/ToDooray/runner`.
    public static func applicationSupportDirectory() throws -> URL {
        try FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appending(path: "ToDooray/runner", directoryHint: .isDirectory)
    }

    /// `onActivity`는 실행기가 출력으로 알린 진행을 받는다(`RunnerActivity`). 실행기 출력을 읽는
    /// 스레드에서 부른다.
    public func run(
        kind: RunnerKind, input: BriefingInput, settings: ModelChoice,
        onActivity: @escaping @Sendable (RunnerActivity) -> Void = { _ in }
    ) async -> Result<RunReport, RunFailure> {
        guard let instructions = Prompt.instructions(for: input.kind),
              let schemaFile = Prompt.schemaFile,
              let standardInput = try? Prompt.standardInput(instructions: instructions, input: input)
        else { return .failure(.missingInstructions) }
        let execution = await execute(
            kind: kind, standardInput: standardInput, schemaFile: schemaFile,
            readsSlack: input.slack != nil, settings: settings, onActivity: onActivity
        )
        return execution.flatMap { execution in
            Answer.decode(execution.answer).map { decoded in
                let checked = decoded.briefing(for: input, runner: kind.name, createdAt: Date())
                return RunReport(
                    briefing: checked.briefing, usedRunnerDefault: execution.usedRunnerDefault, droppedRefs: checked.droppedRefs,
                    droppedDueAts: checked.droppedDueAts,
                    seconds: Double(execution.elapsed.components.seconds) + Double(execution.elapsed.components.attoseconds) / 1e18,
                    costUSD: execution.costUSD, memory: checked.memory
                )
            }
        }
    }

    /// 실행기가 스키마대로 낸 답과 실행 경과. 답의 해석은 부른 쪽(브리핑, Slack 확인)이 한다.
    struct Execution: Sendable {
        /// 비어 있지 않은 답 JSON.
        let answer: Data
        let costUSD: Double?
        let elapsed: Duration
        let usedRunnerDefault: Bool
    }

    /// 실행기를 한 번 돌려 답을 받는다. 고른 모델·추론 강도가 바로 실패하면 실행기 기본값으로 한 번
    /// 더 돌린다. 브리핑과 Slack 확인이 같은 명령줄과 같은 실패 처리를 쓰도록 둘 다 여기를 거친다.
    func execute(
        kind: RunnerKind, standardInput: Data, schemaFile: URL, readsSlack: Bool, settings: ModelChoice,
        onActivity: @escaping @Sendable (RunnerActivity) -> Void = { _ in }
    ) async -> Result<Execution, RunFailure> {
        guard let executable = kind.executable(environment: environment, home: home) else { return .failure(.notInstalled) }
        guard let schemaText = try? String(contentsOf: schemaFile, encoding: .utf8) else { return .failure(.missingInstructions) }
        let folders: (work: URL, answers: URL)
        do {
            folders = try prepareDirectories()
        } catch {
            return .failure(.failed(exitCode: -1))
        }

        func attempt(_ choice: ModelChoice) async -> Attempt {
            let answerFile = folders.answers.appending(path: "\(UUID().uuidString).json")
            defer { try? FileManager.default.removeItem(at: answerFile) }
            let request = RunnerKind.CommandRequest(
                model: choice.model, effort: choice.effort, schemaText: schemaText, schemaFile: schemaFile,
                answerFile: answerFile, readsSlack: readsSlack
            )
            let clock = ContinuousClock()
            let started = clock.now
            var process = ChildProcess.Request(
                executable: executable, arguments: kind.arguments(request),
                environment: childEnvironment(executable: executable),
                directory: folders.work, input: standardInput, timeout: timeout
            )
            let readActivities = kind.activities
            process.onOutputLine = { line in readActivities(line).forEach(onActivity) }
            let exit = await ChildProcess.run(process)
            let elapsed = clock.now - started
            let answerData = (try? Data(contentsOf: answerFile)) ?? Data()
            return Attempt(exit: exit, elapsed: elapsed, answerFile: answerData)
        }

        var result = await attempt(settings)
        var usedRunnerDefault = false
        if case .exited(let status, _, _) = result.exit, status != 0,
           !settings.isRunnerDefault, result.elapsed < fastFailure, !Task.isCancelled {
            result = await attempt(.runnerDefault)
            usedRunnerDefault = true
        }

        switch result.exit {
        case .launchFailed:
            return .failure(.notInstalled)
        case .timedOut:
            return .failure(.timedOut)
        case .cancelled:
            return .failure(.cancelled)
        case .exited(let status, _, _) where status != 0:
            let login = await loginStatus(kind, executable: executable)
            return .failure(login == .loggedOut ? .notLoggedIn : .failed(exitCode: status))
        case .exited(_, let output, _):
            let answer: (data: Data, cost: Double?)
            switch kind.answer {
            case .resultJSON:
                answer = Self.structuredOutput(in: output)
            case .answerFile:
                answer = (result.answerFile, nil)
            }
            guard !answer.data.isEmpty else { return .failure(.emptyAnswer) }
            return .success(Execution(
                answer: answer.data, costUSD: answer.cost, elapsed: result.elapsed, usedRunnerDefault: usedRunnerDefault
            ))
        }
    }

    private struct Attempt {
        let exit: ChildProcess.Exit
        let elapsed: Duration
        let answerFile: Data
    }

    // MARK: - LoginStatus와 함께 쓰는 부분

    func prepareDirectories() throws -> (work: URL, answers: URL) {
        let work = directory.appending(path: "work", directoryHint: .isDirectory)
        let answers = directory.appending(path: "answers", directoryHint: .isDirectory)
        for folder in [work, answers] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        return (work, answers)
    }

    /// 앱의 환경 변수에서 바깥 Claude Code 세션의 표시를 뺀 것. PATH는 실행 파일의 폴더로 시작하고
    /// (npm으로 설치한 codex는 옆의 `node`가 필요하다) launchd가 빼먹는 일반 설치 폴더로 끝난다.
    func childEnvironment(executable: String) -> [String: String] {
        var child = environment.filter { key, _ in key != "CLAUDECODE" && !key.hasPrefix("CLAUDE_CODE_") }
        let folders = [URL(filePath: executable).deletingLastPathComponent().path]
            + (environment["PATH"] ?? "").split(separator: ":").map(String.init)
            + ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        var seen = Set<String>()
        child["PATH"] = folders.filter { !$0.isEmpty && seen.insert($0).inserted }.joined(separator: ":")
        return child
    }

    /// Claude의 결과 객체를 찾는다. `--output-format json`은 결과 객체 하나를, 여기에 `--verbose`를
    /// 더하면 메시지 배열을, `stream-json`은 한 줄에 사건 하나씩을 출력한다. 여러 개면 마지막 `result`
    /// 항목을 쓴다. 답은 그 `structured_output`이고, 없거나 null이면 빈 답으로 본다.
    static func structuredOutput(in output: Data) -> (data: Data, cost: Double?) {
        let messages: [[String: Any]]
        if let parsed = try? JSONSerialization.jsonObject(with: output) {
            messages = (parsed as? [[String: Any]]) ?? [(parsed as? [String: Any]) ?? [:]]
        } else {
            let lines = output.split(separator: UInt8(ascii: "\n"))
            messages = lines.compactMap { (try? JSONSerialization.jsonObject(with: Data($0))) as? [String: Any] }
            guard !messages.isEmpty else { return (output, nil) }
        }
        guard let result = messages.last(where: { $0["type"] as? String == "result" }) else { return (Data(), nil) }
        let cost = result["total_cost_usd"] as? Double
        guard let answer = result["structured_output"], !(answer is NSNull),
              let data = try? JSONSerialization.data(withJSONObject: answer, options: [.fragmentsAllowed])
        else { return (Data(), cost) }
        return (data, cost)
    }
}
