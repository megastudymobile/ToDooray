// Author: JunyoungJung · 2026-12-02
import Briefing
import Foundation
import Observation

/// 두 실행기의 로그인 상태. 설정 탭과 처음 켜기가 함께 본다.
///
/// `claude auth status`·`codex login status`를 실행해 묻기만 하고, 로그인·로그아웃은 하지 않는다.
/// `LoginStatus`에는 구독 종류만 들어 있어 계정 식별자가 화면이나 로그에 나가지 않는다.
@MainActor
@Observable
final class RunnerAccounts {
    /// 없는 실행기는 아직 확인하는 중이다.
    private(set) var statuses: [RunnerName: LoginStatus] = [:]

    @ObservationIgnored private let check: @Sendable (RunnerName) async -> LoginStatus
    @ObservationIgnored private var refreshTask: Task<Void, Never>?

    init(check: @escaping @Sendable (RunnerName) async -> LoginStatus = RunnerAccounts.askRunner) {
        self.check = check
    }

    func status(_ runner: RunnerName) -> LoginStatus? {
        statuses[runner]
    }

    /// 로그인된 실행기가 하나라도 있는지. 둘 다 확인하기 전에는 false.
    var hasLoggedInRunner: Bool {
        statuses.values.contains(where: \.isLoggedIn)
    }

    var isChecking: Bool { refreshTask != nil }

    /// 두 실행기에 다시 묻는다. 묻는 중이면 그 결과를 기다린다.
    @discardableResult
    func refresh() -> Task<Void, Never> {
        if let refreshTask { return refreshTask }
        statuses = [:]
        let check = check
        let task = Task { [weak self] in
            async let claude = check(.claude)
            async let codex = check(.codex)
            let results = await [RunnerName.claude: claude, .codex: codex]
            guard let self else { return }
            self.statuses = results
            self.refreshTask = nil
        }
        refreshTask = task
        return task
    }

    /// 실제 실행기에 묻는다. 작업 폴더를 만들지 못하면 상태를 알 수 없다.
    nonisolated static func askRunner(_ name: RunnerName) async -> LoginStatus {
        guard let directory = try? Runner.applicationSupportDirectory() else { return .unknown }
        return await Runner(directory: directory).loginStatus(RunnerKind.named(name))
    }
}
