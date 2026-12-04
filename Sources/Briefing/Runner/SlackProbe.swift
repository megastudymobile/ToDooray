// Author: JunyoungJung · 2026-12-02
import Foundation

/// 브리핑을 실행하는 AI 계정이 Slack을 읽을 수 있는지. 앱은 Slack을 직접 읽지 않으므로, 실행기에
/// 직접 물어본 결과다.
public enum SlackStatus: Hashable, Sendable {
    /// 참여 중인 채널 목록을 받았다. 워크스페이스 이름과 채널 수는 실행기가 알려 줄 때만 있다.
    case connected(workspace: String?, channelCount: Int?, checkedAt: Date)
    /// Slack 연결은 있지만 인증이 끊겼거나 권한이 없다. 브리핑 결과에서 Slack을 읽지 못했다고 나온
    /// 경우도 여기다.
    case needsAuth(checkedAt: Date)
    /// 이 실행기 계정에는 부를 수 있는 Slack 도구가 없다.
    case unsupported(RunnerName)
    /// 확인 자체를 하지 못했다. `reason`은 앱이 정한 짧은 설명이고, 실행기가 쓴 글은 담지 않는다.
    case failed(reason: String)
}

/// "지금 확인"의 실제 실행. 브리핑과 같은 명령줄(같은 Slack 읽기 도구 허용)로 실행기를 한 번 돌려,
/// 참여 중인 채널 목록 도구를 한 번만 부르게 한다. 메시지 본문은 읽지 않게 하고, 답에는 워크스페이스
/// 이름과 채널 수만 받는다.
///
///     let status = await SlackProbe.check(runner: runner, kind: .claude, workspace: "", settings: choice)
public enum SlackProbe {
    /// 채널 목록 한 번이면 충분하다. 2026-12-02 확인: codex 28초, claude 8초.
    public static let standardTimeout: Duration = .seconds(180)

    public static func check(
        runner: Runner, kind: RunnerKind, workspace: String, settings: ModelChoice, now: @Sendable () -> Date = Date.init
    ) async -> SlackStatus {
        guard let instructions = Prompt.slackProbeInstructions, let schemaFile = Prompt.slackProbeSchemaFile else {
            return .failed(reason: describe(.missingInstructions))
        }
        let execution = await runner.execute(
            kind: kind, standardInput: standardInput(instructions: instructions, workspace: workspace),
            schemaFile: schemaFile, readsSlack: true, settings: settings
        )
        switch execution {
        case .success(let execution):
            return status(answer: execution.answer, runner: kind.name, checkedAt: now())
        case .failure(let failure):
            return .failed(reason: describe(failure))
        }
    }

    /// 실행기가 표준 입력으로 읽는 글. 워크스페이스 이름은 사용자가 정했을 때만 붙인다.
    static func standardInput(instructions: String, workspace: String) -> Data {
        let name = workspace.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return Data(instructions.utf8) }
        return Data("\(instructions)\n\n## 입력\n\n확인할 워크스페이스: \(name)\n".utf8)
    }

    /// 스키마 `Prompts/schema/slack-probe.json`의 답.
    private struct Answer: Decodable {
        enum Connector: String, Decodable {
            case available, needsAuth, unavailable, failed
        }

        let connector: Connector
        let workspace: String?
        let channelCount: Int?
    }

    /// 답을 상태로 바꾼다. 도구 이름과 이유 글은 읽지 않는다.
    static func status(answer: Data, runner: RunnerName, checkedAt: Date) -> SlackStatus {
        guard let answer = try? JSONDecoder().decode(Answer.self, from: answer) else {
            return .failed(reason: describe(.invalidAnswer("slack probe")))
        }
        switch answer.connector {
        case .available:
            let workspace = answer.workspace?.trimmingCharacters(in: .whitespacesAndNewlines)
            return .connected(
                workspace: workspace?.isEmpty == false ? workspace : nil,
                channelCount: answer.channelCount.flatMap { $0 >= 0 ? $0 : nil },
                checkedAt: checkedAt
            )
        case .needsAuth:
            return .needsAuth(checkedAt: checkedAt)
        case .unavailable:
            return .unsupported(runner)
        case .failed:
            return .failed(reason: "Slack 도구 호출이 실패함")
        }
    }

    static func describe(_ failure: RunFailure) -> String {
        switch failure {
        case .notInstalled: "실행기를 찾지 못함"
        case .notLoggedIn: "실행기에 로그인하지 않음"
        case .timedOut: "시간 안에 끝나지 않음"
        case .failed(let code): "실행기가 실패함 (코드 \(code))"
        case .emptyAnswer, .invalidAnswer: "답을 읽지 못함"
        case .missingInstructions: "앱에 확인 지시문이 없음"
        case .cancelled: "확인을 취소함"
        }
    }
}
