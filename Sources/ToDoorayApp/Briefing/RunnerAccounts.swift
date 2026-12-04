// Author: JunyoungJung · 2026-12-02
import Briefing
import Foundation
import Observation

/// 설정과 처음 켜기가 공유하는 AI 계정 상태. 설정에서 Codex 모델 목록도 조회한다.
@MainActor
@Observable
final class RunnerAccounts {
    enum CodexModels: Equatable {
        case idle, loading, loaded([String]), failed

        var names: [String] {
            guard case .loaded(let names) = self else { return [] }
            return names
        }
    }

    /// 없는 실행기는 아직 확인하는 중이다.
    private(set) var statuses: [RunnerName: LoginStatus] = [:]
    private(set) var codexModels: CodexModels = .idle

    private let runner: Runner
    @ObservationIgnored private var refreshTask: Task<Void, Never>?

    init(runner: Runner) {
        self.runner = runner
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
        let task = Task { [weak self, runner] in
            async let claude = runner.loginStatus(.claude)
            async let codex = runner.loginStatus(.codex)
            let results = await [RunnerName.claude: claude, .codex: codex]
            guard let self else { return }
            self.statuses = results
            self.refreshTask = nil
        }
        refreshTask = task
        return task
    }

    func refreshCodexModels() {
        guard codexModels != .loading else { return }
        codexModels = .loading
        Task { [weak self, runner] in
            guard let names = await runner.codexModels() else {
                self?.codexModels = .failed
                return
            }
            self?.codexModels = .loaded(names)
        }
    }
}
