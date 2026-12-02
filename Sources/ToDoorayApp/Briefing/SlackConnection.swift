// Author: JunyoungJung · 2026-12-02
import Briefing
import Foundation
import Observation

/// 실행기마다 마지막으로 안 Slack 연결 상태. 연결 탭과 디버그 콘솔이 함께 본다.
///
/// 상태는 두 곳에서 온다. "지금 확인"이 실행기에 직접 물은 결과(`SlackProbe`)와, 오늘 브리핑의
/// 확인 범위에 Slack을 읽지 못했다고 남은 기록이다. 메모리에만 두고 저장하지 않는다. 앱을 다시
/// 켜면 다시 확인한다.
@MainActor
@Observable
final class SlackConnection {
    /// 없는 실행기는 아직 확인하지 않았다.
    private(set) var statuses: [RunnerName: SlackStatus] = [:]
    private(set) var checking: Set<RunnerName> = []

    typealias Probe = @Sendable (_ runner: RunnerName, _ workspace: String, _ choice: ModelChoice) async -> SlackStatus

    @ObservationIgnored private let probe: Probe
    @ObservationIgnored private let loadBriefings: @MainActor () async -> [Briefing]
    @ObservationIgnored private var tasks: [RunnerName: Task<Void, Never>] = [:]

    init(probe: @escaping Probe = SlackConnection.askRunner, loadBriefings: @escaping @MainActor () async -> [Briefing] = { [] }) {
        self.probe = probe
        self.loadBriefings = loadBriefings
    }

    func status(_ runner: RunnerName) -> SlackStatus? {
        statuses[runner]
    }

    /// `runner`로 Slack 연결을 한 번 확인한다. 확인하는 중이면 그 결과를 기다린다. 모델은 브리핑에
    /// 쓰는 것과 같고, 추론 강도는 채널 목록 한 번이면 되므로 낮춘다.
    @discardableResult
    func check(_ runner: RunnerName, settings: BriefingSettings) -> Task<Void, Never> {
        if let running = tasks[runner] { return running }
        checking.insert(runner)
        let probe = probe
        let workspace = settings.slack.workspace
        let choice = ModelChoice(model: settings.realtime.model[runner], effort: .low)
        let task = Task { [weak self] in
            let status = await probe(runner, workspace, choice)
            guard let self else { return }
            self.statuses[runner] = status
            self.checking.remove(runner)
            self.tasks[runner] = nil
        }
        tasks[runner] = task
        return task
    }

    /// 오늘 브리핑 기록을 다시 읽어 Slack을 읽지 못한 실행기를 "인증 필요"로 바꾼다.
    func refreshFromBriefings() async {
        note(await loadBriefings())
    }

    /// 실행기마다 Slack을 다룬 마지막 브리핑을 본다. 그 브리핑이 Slack을 읽지 못했고 마지막 확인보다
    /// 늦으면 "인증 필요"로 바꾼다. 연결 없음과 확인 실패는 브리핑보다 자세하므로 그대로 둔다.
    func note(_ briefings: [Briefing]) {
        for runner in RunnerName.allCases {
            let latest = briefings
                .filter { $0.runner == runner && ($0.coverage.unavailable[.slack] != nil || $0.coverage.checked[.slack] != nil) }
                .max { $0.createdAt < $1.createdAt }
            guard let latest, latest.coverage.unavailable[.slack] != nil else { continue }
            switch statuses[runner] {
            case nil:
                break
            case .connected(_, _, let checkedAt), .needsAuth(let checkedAt):
                guard checkedAt < latest.createdAt else { continue }
            case .unsupported, .failed:
                continue
            }
            statuses[runner] = .needsAuth(checkedAt: latest.createdAt)
        }
    }

    /// 실제 실행기에 묻는다. 작업 폴더는 브리핑 실행기와 같은 곳을 쓴다.
    nonisolated static func askRunner(_ name: RunnerName, workspace: String, choice: ModelChoice) async -> SlackStatus {
        guard let directory = try? Runner.applicationSupportDirectory() else {
            return .failed(reason: "작업 폴더를 만들지 못함")
        }
        let runner = Runner(directory: directory, timeout: SlackProbe.standardTimeout)
        return await SlackProbe.check(runner: runner, kind: RunnerKind.named(name), workspace: workspace, settings: choice)
    }
}

/// 연결 탭의 상태 글자. 화면 모양은 `SettingsConnections.swift`가 정하고, 여기서는 글자만 만든다.
enum ConnectionText {
    /// 요약 줄과 실행기 줄의 상태 표시. `settled`가 false면 점선 테두리로 그린다(설정 필요, 인증 필요).
    struct Badge: Equatable {
        let label: String
        let settled: Bool
    }

    /// 업무·메신저 줄. 둘 다 같은 개인 API 토큰으로 읽는다.
    static func dooray(_ state: AppState) -> Badge {
        switch state {
        case .needsSetup: Badge(label: "설정 필요", settled: false)
        case .loading: Badge(label: "확인 중", settled: true)
        case .loaded, .stale: Badge(label: "연결됨", settled: true)
        case .failed: Badge(label: "연결 안 됨", settled: false)
        case .authFailed: Badge(label: "인증 실패", settled: false)
        }
    }

    /// 메일은 P12 전까지 늘 설정 필요다.
    static let mail = Badge(label: "설정 필요", settled: false)

    static func slack(_ status: SlackStatus?, checking: Bool) -> Badge {
        if checking { return Badge(label: "확인 중", settled: true) }
        return switch status {
        case nil: Badge(label: "확인 전", settled: false)
        case .connected: Badge(label: "연결됨", settled: true)
        case .needsAuth: Badge(label: "인증 필요", settled: false)
        case .unsupported: Badge(label: "연결 없음", settled: false)
        case .failed: Badge(label: "확인 실패", settled: false)
        }
    }

    /// 요약의 Slack 줄. 브리핑이 쓰는 실행기의 상태다.
    static func slackSummary(_ settings: SlackSettings, status: SlackStatus?, checking: Bool) -> Badge {
        settings.enabled ? slack(status, checking: checking) : Badge(label: "사용 안 함", settled: true)
    }

    /// 실행기 줄의 설명. 예: `14:02 확인 · 채널 15개 · 사용 중`
    static func slackDetail(_ status: SlackStatus?, inUse: Bool, timeZone: TimeZone = .current) -> String {
        var parts: [String] = []
        switch status {
        case .connected(let workspace, let channels, let checkedAt):
            parts.append("\(clock(checkedAt, timeZone)) 확인")
            if let workspace { parts.append(workspace) }
            if let channels { parts.append("채널 \(channels)개") }
        case .needsAuth(let checkedAt):
            parts.append("\(clock(checkedAt, timeZone)) 확인")
        case .unsupported(let runner):
            parts.append("\(BriefingText.runnerName(runner)) 계정에 Slack 연결이 없음")
        case .failed(let reason):
            parts.append(reason)
        case nil:
            break
        }
        if inUse { parts.append("사용 중") }
        return parts.joined(separator: " · ")
    }

    /// 연결 방법 안내. 앱은 연결하지 않고, 각 서비스에서 할 일만 알려 준다.
    static func howToConnect(_ runner: RunnerName) -> String {
        switch runner {
        case .claude:
            "claude.ai 설정의 커넥터에서 Slack을 연결합니다. 연결했는데도 인증 필요로 나오면 터미널에서 claude를 실행하고 /mcp에서 claude.ai Slack을 다시 인증합니다."
        case .codex:
            "Codex는 ChatGPT 계정에 연결한 Slack 앱으로 읽습니다. ChatGPT 또는 Codex 앱의 앱(커넥터) 설정에서 Slack을 연결합니다."
        }
    }

    static let probeNote = "참여 중인 채널 목록을 읽기 전용으로 한 번 조회해 확인합니다. 메시지는 읽지 않습니다."
    static let codexWriteWarning = "Codex의 Slack 연결에는 메시지 보내기·수정·삭제 도구도 열려 있고, 앱이 읽기 도구만 남길 수 없습니다. 쓰지 않게 막는 것은 브리핑 지시문뿐입니다."
    static let tokenNote = "앱은 Slack 토큰을 저장하지 않습니다. 브리핑에 쓰는 AI 계정의 Slack 연결로 읽고, 연결은 그 서비스의 커넥터 설정에서 합니다."
    static let disconnectNote = "연결이 끊기면 브리핑에 \"확인 못 함 · Slack\"이 나오고 이 탭의 상태가 \"인증 필요\"로 바뀝니다."

    private static func clock(_ date: Date, _ timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }
}
