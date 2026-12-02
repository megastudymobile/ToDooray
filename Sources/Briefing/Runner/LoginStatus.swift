// Author: JunyoungJung · 2026-12-02
import Foundation

/// 이 사용자 계정으로 실행기를 돌릴 수 있는지. 계정 식별자(메일, 조직, 키)는 읽어 들이지 않으므로
/// 화면·로그·저장에 써도 된다.
public enum LoginStatus: Hashable, Sendable {
    /// `plan`은 실행기가 알려 주는 구독 종류나 로그인 방식(예: `team`, `ChatGPT`). 알려 주지 않으면 nil.
    case loggedIn(plan: String?)
    case loggedOut
    case notInstalled
    /// 상태 명령이 실패했거나 읽을 수 없는 내용을 출력했다.
    case unknown

    public var isLoggedIn: Bool {
        if case .loggedIn = self { true } else { false }
    }
}

extension Runner {
    /// 실행기에 직접 묻는다: `claude auth status` 또는 `codex login status`.
    public func loginStatus(_ kind: RunnerKind) async -> LoginStatus {
        guard let executable = kind.executable(environment: environment, home: home) else { return .notInstalled }
        return await loginStatus(kind, executable: executable)
    }

    func loginStatus(_ kind: RunnerKind, executable: String) async -> LoginStatus {
        guard let directory = try? prepareDirectories().work else { return .unknown }
        let exit = await ChildProcess.run(ChildProcess.Request(
            executable: executable, arguments: kind.loginArguments,
            environment: childEnvironment(executable: executable),
            directory: directory, input: Data(), timeout: .seconds(20)
        ))
        guard case .exited(let status, let output, let error) = exit else { return .unknown }
        return kind.readLogin(status, output, error)
    }
}
