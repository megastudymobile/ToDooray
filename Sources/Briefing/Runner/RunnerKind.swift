// Author: JunyoungJung · 2026-12-02
import Foundation

/// 명령줄 AI마다 다른 것을 모두 데이터로 둔 표. `Runner`는 이 값만 읽고 실행기 이름으로 분기하지
/// 않으므로, 세 번째 실행기는 항목 하나를 더하면 된다.
public struct RunnerKind: Sendable {
    /// 명령이 끝난 뒤 답을 어디서 읽는지.
    enum AnswerSource: Sendable {
        /// 표준 출력의 결과 객체. 답은 그 안의 `structured_output`이다(`Runner.structuredOutput`).
        case resultJSON
        /// 명령줄이 `CommandRequest.answerFile`로 지정한 파일.
        case answerFile
    }

    /// 명령줄 하나를 만드는 데 필요한 값.
    struct CommandRequest: Sendable {
        let model: String
        let effort: Effort
        /// 답 스키마의 글. 인자로 받는 실행기용.
        let schemaText: String
        /// 같은 스키마의 파일. 경로로 받는 실행기용.
        let schemaFile: URL
        let answerFile: URL
        /// 입력이 AI에게 Slack을 읽으라고 하는지.
        let readsSlack: Bool
    }

    public let name: RunnerName
    /// 실행 파일을 직접 지정하는 환경 변수. 값이 있으면 다른 위치는 찾지 않는다.
    let overrideVariable: String
    /// PATH보다 먼저 확인하는 위치. `~`는 홈 폴더다.
    let preferredPaths: [String]
    /// PATH 다음에 확인하는 위치. launchd가 앱에 주는 PATH에는 시스템 폴더만 있다.
    let knownPaths: [String]
    let arguments: @Sendable (CommandRequest) -> [String]
    let answer: AnswerSource
    /// 실행 중 표준 출력 한 줄을 진행으로 읽는다. 진행이 아닌 줄은 빈 배열이다.
    let activities: @Sendable (_ line: Data) -> [RunnerActivity]
    let loginArguments: [String]
    let readLogin: @Sendable (_ status: Int32, _ output: Data, _ error: Data) -> LoginStatus

    public static func named(_ name: RunnerName) -> RunnerKind {
        switch name {
        case .claude: .claude
        case .codex: .codex
        }
    }
}

// MARK: - Claude

extension RunnerKind {
    /// claude.ai Slack 커넥터의 읽기 도구. 게시·반응·업로드 도구는 넣지 않는다.
    static let slackReadTools = [
        "mcp__claude_ai_Slack__slack_search_public_and_private",
        "mcp__claude_ai_Slack__slack_search_public",
        "mcp__claude_ai_Slack__slack_read_channel",
        "mcp__claude_ai_Slack__slack_read_thread",
        "mcp__claude_ai_Slack__slack_list_user_channels",
        "mcp__claude_ai_Slack__slack_search_users",
    ]

    /// `allowedMcpServers`를 서버 이름으로 허용하면 claude.ai Slack 커넥터까지 빠진다. 주소 패턴
    /// `https://*`로 허용해야 커넥터는 남고 `npx` 등으로 띄우는 로컬 MCP 서버는 뜨지 않는다.
    static let unattendedSettings = #"{"disableAllHooks":true,"allowedMcpServers":[{"serverUrl":"https://*"}]}"#

    /// 표준 입력에서 프롬프트를 읽는 `claude -p`.
    ///
    /// - `dontAsk`는 `--allowedTools`에 있는 것만 실행하고 나머지는 묻지 않고 거부한다. 목록은
    ///   Slack 읽기 도구뿐이고, 입력이 Slack을 요구하지 않으면 아무것도 없다.
    /// - `unattendedSettings`와 `--disable-slash-commands`는 사용자의 훅·스킬·로컬 MCP 서버를 무인
    ///   실행에서 빼면서 claude.ai 커넥터는 남긴다. `--setting-sources ""`와 `--strict-mcp-config`는
    ///   둘 다 Slack 커넥터까지 빼므로, strict MCP는 Slack을 읽지 않을 때만 쓴다.
    /// - 세션을 저장하지 않아 수집한 메시지가 실행 기록에 쌓이지 않는다.
    /// - `stream-json`은 일하는 동안 한 줄씩 사건을 내고 마지막 줄에 결과 객체를 낸다. 진행 표시가
    ///   도구 호출을 보려고 쓴다. 이 형식은 `--verbose`가 있어야 한다.
    public static let claude = RunnerKind(
        name: .claude,
        overrideVariable: "TODOORAY_CLAUDE",
        // 네이티브 설치본은 스스로 갱신된다. PATH의 Homebrew cask는 한참 뒤처질 수 있다
        // (2026-12-02 같은 Mac에서 2.1.128과 2.1.334).
        preferredPaths: ["~/.local/bin/claude"],
        knownPaths: ["/opt/homebrew/bin/claude", "/usr/local/bin/claude"],
        arguments: { request in
            var arguments = [
                "-p", "--no-session-persistence",
                "--output-format", "stream-json", "--verbose", "--json-schema", request.schemaText,
                "--permission-mode", "dontAsk",
                "--settings", unattendedSettings, "--disable-slash-commands",
            ]
            if request.readsSlack {
                arguments += ["--allowedTools", slackReadTools.joined(separator: ",")]
            } else {
                arguments += ["--strict-mcp-config"]
            }
            if !request.model.isEmpty { arguments += ["--model", request.model] }
            if request.effort != .runnerDefault { arguments += ["--effort", request.effort.rawValue] }
            return arguments
        },
        answer: .resultJSON,
        activities: RunnerActivity.claude,
        loginArguments: ["auth", "status"],
        readLogin: { _, output, _ in
            // 이 두 키만 읽는다. 나머지는 계정을 드러내므로 읽지 않는다.
            struct Status: Decodable {
                let loggedIn: Bool
                let subscriptionType: String?
            }
            guard let status = try? JSONDecoder().decode(Status.self, from: output) else { return .unknown }
            return status.loggedIn ? .loggedIn(plan: status.subscriptionType) : .loggedOut
        }
    )
}

// MARK: - Codex

extension RunnerKind {
    /// 표준 입력(`-`)에서 프롬프트를 읽는 `codex exec`.
    ///
    /// 샌드박스와 승인 정책을 명령줄에서 정해 사용자 `config.toml`이 느슨하게 바꾸지 못하게 한다.
    /// 읽기 전용이고, 막힌 명령은 승인을 묻지 않고 실패한다. 답은 스키마로 검사된 파일로 받는다.
    /// `--json`은 일하는 동안 사건을 한 줄씩 표준 출력에 낸다. 진행 표시가 도구 호출을 보려고 쓴다.
    ///
    /// Slack은 `codex mcp list`에 나오지 않는 ChatGPT 앱 커넥터(`codex_apps`의 Slack)로 읽는다
    /// (2026-12-02 확인: 채널 목록 도구 호출이 승인 없이 끝났다). 읽기 전용 샌드박스는 셸과 파일만
    /// 막으므로 이 커넥터의 쓰기 도구도 모델에게 보인다. `apps.<커넥터 ID>.tools` 설정으로 읽기
    /// 도구만 남기려 한 두 번의 시도는 Slack 도구가 모두 사라져 쓰지 않았다. 쓰지 말라는 것은 지시문이
    /// 막는다.
    public static let codex = RunnerKind(
        name: .codex,
        overrideVariable: "TODOORAY_CODEX",
        // ChatGPT 앱 안의 codex는 앱과 함께 갱신된다. PATH의 오래된 codex는 사용자 config.toml의
        // 모델을 모를 수 있다.
        preferredPaths: ["/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex"],
        knownPaths: ["/opt/homebrew/bin/codex", "/usr/local/bin/codex"],
        arguments: { request in
            var arguments = [
                "exec", "--json", "--ephemeral", "--skip-git-repo-check",
                "-s", "read-only", "-c", #"approval_policy="never""#,
                "--output-schema", request.schemaFile.path, "-o", request.answerFile.path,
            ]
            if !request.model.isEmpty { arguments += ["-m", request.model] }
            if request.effort != .runnerDefault { arguments += ["-c", #"model_reasoning_effort="\#(request.effort.rawValue)""#] }
            return arguments + ["-"]
        },
        answer: .answerFile,
        activities: RunnerActivity.codex,
        loginArguments: ["login", "status"],
        readLogin: { status, output, error in
            // 첫 줄에 가린 API 키가 나올 수 있어 로그인 방식만 남긴다.
            let text = String(decoding: output.isEmpty ? error : output, as: UTF8.self)
            let firstLine = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
            guard status == 0 else { return .loggedOut }
            if firstLine.contains("ChatGPT") { return .loggedIn(plan: "ChatGPT") }
            if firstLine.localizedCaseInsensitiveContains("API key") { return .loggedIn(plan: "API key") }
            return .loggedIn(plan: nil)
        }
    )
}

// MARK: - 실행 파일 찾기

extension RunnerKind {
    /// 순서: 지정 환경 변수 → 우선 위치 → PATH → 알려진 위치. 환경 변수가 있는데 실행할 수 없으면
    /// 아무것도 찾지 않는다. 오타 때문에 다른 실행 파일이 돌지 않게 하기 위해서다.
    func executable(environment: [String: String], home: String) -> String? {
        let fileManager = FileManager.default
        if let chosen = environment[overrideVariable], !chosen.isEmpty {
            return fileManager.isExecutableFile(atPath: chosen) ? chosen : nil
        }
        let onPath = (environment["PATH"] ?? "")
            .split(separator: ":")
            .map { "\($0)/\(name.rawValue)" }
        let candidates = preferredPaths + onPath + knownPaths
        return candidates
            .map { $0.hasPrefix("~/") ? home + $0.dropFirst() : $0 }
            .first { fileManager.isExecutableFile(atPath: $0) }
    }
}
