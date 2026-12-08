// Author: JunyoungJung · 2026-12-02
import Foundation

/// 사용자가 브리핑에 대해 고르는 모든 값. 기본값은 기존 브리핑의 `settings.py`와 같다.
///
/// 필드는 설정 폼이 고치는 평범한 값이고, 검사는 디코딩에서 한다. 허용 범위를 벗어난 값이 든
/// 파일은 고쳐 읽지 않고 디코딩에 실패한다. 빠진 키는 기본값을 써서 예전 파일도 읽힌다.
public struct BriefingSettings: Hashable, Sendable {
    public static let fullIntervalChoices = [1, 2, 3, 4]

    public var workHours: WorkHours
    /// 전체 브리핑 사이의 시간(시). `fullIntervalChoices` 중 하나.
    public var fullIntervalHours: Int
    public var realtime: RealtimeSettings
    public var retention: Retention
    public var slack: SlackSettings

    public init(
        workHours: WorkHours = .standard,
        fullIntervalHours: Int = 2,
        realtime: RealtimeSettings = RealtimeSettings(),
        retention: Retention = .standard,
        slack: SlackSettings = SlackSettings()
    ) {
        self.workHours = workHours
        self.fullIntervalHours = fullIntervalHours
        self.realtime = realtime
        self.retention = retention
        self.slack = slack
    }
}

/// 브리핑이 Slack을 읽을지와 업무용 워크스페이스 이름. Slack은 앱이 직접 읽지 않고, 브리핑을
/// 실행하는 AI가 자기 계정의 Slack 연결로 읽는다.
public struct SlackSettings: Hashable, Sendable, Codable {
    public var enabled: Bool
    /// AI에게 알려 줄 워크스페이스 이름. 비어 있으면 AI가 연결된 워크스페이스를 그대로 쓴다.
    public var workspace: String
    /// Codex로 실행할 때도 Slack을 읽을지. Codex의 Slack 커넥터는 보내기·수정·삭제 도구까지 열어
    /// 두고 읽기 도구만 남길 수 없어서, 쓰지 않게 막는 것은 지시문뿐이다. 그래서 기본은 꺼짐이고,
    /// 사용자가 연결 탭의 경고를 보고 직접 켠다.
    public var allowCodex: Bool

    public init(enabled: Bool = true, workspace: String = "", allowCodex: Bool = false) {
        self.enabled = enabled
        self.workspace = workspace
        self.allowCodex = allowCodex
    }

    /// 이 실행기로 브리핑할 때 Slack을 읽는가. Claude는 읽기 도구만 허용해서 실행한다.
    public func reads(with runner: RunnerName) -> Bool {
        guard enabled else { return false }
        switch runner {
        case .claude: return true
        case .codex: return allowCodex
        }
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, workspace, allowCodex
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        workspace = try container.decodeIfPresent(String.self, forKey: .workspace) ?? ""
        allowCodex = try container.decodeIfPresent(Bool.self, forKey: .allowCodex) ?? false
    }
}

extension BriefingSettings: Codable {
    private enum CodingKeys: String, CodingKey {
        case workHours, fullIntervalHours, realtime, retention, slack
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = BriefingSettings()
        workHours = try container.decodeIfPresent(WorkHours.self, forKey: .workHours) ?? defaults.workHours
        fullIntervalHours = try container.decodeIfPresent(Int.self, forKey: .fullIntervalHours) ?? defaults.fullIntervalHours
        guard Self.fullIntervalChoices.contains(fullIntervalHours) else {
            throw DecodingError.dataCorruptedError(forKey: .fullIntervalHours, in: container, debugDescription: "The interval must be 1, 2, 3 or 4 hours")
        }
        realtime = try container.decodeIfPresent(RealtimeSettings.self, forKey: .realtime) ?? defaults.realtime
        retention = try container.decodeIfPresent(Retention.self, forKey: .retention) ?? defaults.retention
        slack = try container.decodeIfPresent(SlackSettings.self, forKey: .slack) ?? defaults.slack
    }
}

/// 실시간 감시가 주기적으로 확인하는 출처. Slack은 없다. 전체 브리핑 때 AI가 자기 커넥터로
/// 읽는다.
public enum RealtimeSource: String, CaseIterable, Codable, Sendable {
    case chat, task, mail
}

/// 실시간 알림에 보여 줄 내용.
public enum NotifyStyle: String, CaseIterable, Codable, Sendable {
    /// 할 일 제목.
    case summary
    /// 도착한 할 일의 개수만.
    case count
}

/// 실행기의 추론 강도. `runnerDefault`는 옵션을 넘기지 않아 실행기 자체 설정을 그대로 쓴다.
public enum Effort: String, CaseIterable, Codable, Sendable {
    case runnerDefault = ""
    case low, medium, high, xhigh, max

    /// Codex에는 `xhigh`와 `max`가 없다.
    public static func choices(for runner: RunnerName) -> [Effort] {
        switch runner {
        case .claude: allCases
        case .codex: [.runnerDefault, .low, .medium, .high]
        }
    }
}

/// 실행기마다 하나씩 두는 값.
public struct PerRunner<Value: Hashable & Sendable & Codable>: Hashable, Sendable, Codable {
    public var claude: Value
    public var codex: Value

    public init(claude: Value, codex: Value) {
        self.claude = claude
        self.codex = codex
    }

    public subscript(runner: RunnerName) -> Value {
        get {
            switch runner {
            case .claude: claude
            case .codex: codex
            }
        }
        set {
            switch runner {
            case .claude: claude = newValue
            case .codex: codex = newValue
            }
        }
    }
}

public struct RealtimeSettings: Hashable, Sendable {
    public static let minuteRange = 1...120

    public var enabled: Bool
    public var runner: RunnerName
    public var sources: Set<RealtimeSource>
    /// 새 항목이 마지막으로 들어온 뒤 실행을 시작하기까지 기다리는 시간. `minuteRange` 안의 값.
    public var cooldownMinutes: Int
    /// 바뀐 업무를 확인하는 주기. `minuteRange` 안의 값.
    public var taskPollMinutes: Int
    public var notify: NotifyStyle
    /// 빈 이름은 실행기의 기본 모델을 쓴다. Codex는 계정마다 쓸 수 있는 모델 이름이 달라서
    /// 여기에 기본값을 두지 않는다.
    public var model: PerRunner<String>
    public var effort: PerRunner<Effort>
    /// 메신저 메시지에서 트리거 규칙 대신 Jev 판정을 쓴다. 사용자가 TypeSafe API 키를 저장하면 켜지고,
    /// 키를 지우면 꺼진다. 예전 파일에는 없으므로 꺼짐으로 읽는다.
    public var jevEnabled: Bool

    public init(
        enabled: Bool = false,
        runner: RunnerName = .claude,
        sources: Set<RealtimeSource> = [.chat, .task],
        cooldownMinutes: Int = 5,
        taskPollMinutes: Int = 10,
        notify: NotifyStyle = .summary,
        model: PerRunner<String> = PerRunner(claude: "opus", codex: ""),
        effort: PerRunner<Effort> = PerRunner(claude: .medium, codex: .medium),
        jevEnabled: Bool = false
    ) {
        self.enabled = enabled
        self.runner = runner
        self.sources = sources
        self.cooldownMinutes = cooldownMinutes
        self.taskPollMinutes = taskPollMinutes
        self.notify = notify
        self.model = model
        self.effort = effort
        self.jevEnabled = jevEnabled
    }

    /// 모델 이름은 실행기에 인자 하나로 넘어가므로, 옵션처럼 보이거나 공백이 든 값은 거절한다.
    /// 비어 있으면 실행기의 기본값이다.
    public static func isValidModelName(_ name: String) -> Bool {
        name.isEmpty || name.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._:\[\]-]{0,59}/) != nil
    }
}

extension RealtimeSettings: Codable {
    private enum CodingKeys: String, CodingKey {
        case enabled, runner, sources, cooldownMinutes, taskPollMinutes, notify, model, effort, jevEnabled
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = RealtimeSettings()
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? defaults.enabled
        runner = try container.decodeIfPresent(RunnerName.self, forKey: .runner) ?? defaults.runner
        sources = try container.decodeIfPresent([RealtimeSource].self, forKey: .sources).map(Set.init) ?? defaults.sources
        notify = try container.decodeIfPresent(NotifyStyle.self, forKey: .notify) ?? defaults.notify
        jevEnabled = try container.decodeIfPresent(Bool.self, forKey: .jevEnabled) ?? defaults.jevEnabled

        cooldownMinutes = try container.decodeIfPresent(Int.self, forKey: .cooldownMinutes) ?? defaults.cooldownMinutes
        taskPollMinutes = try container.decodeIfPresent(Int.self, forKey: .taskPollMinutes) ?? defaults.taskPollMinutes
        guard Self.minuteRange.contains(cooldownMinutes) else {
            throw DecodingError.dataCorruptedError(forKey: .cooldownMinutes, in: container, debugDescription: "Minutes must be within 1...120")
        }
        guard Self.minuteRange.contains(taskPollMinutes) else {
            throw DecodingError.dataCorruptedError(forKey: .taskPollMinutes, in: container, debugDescription: "Minutes must be within 1...120")
        }

        model = try container.decodeIfPresent(PerRunner<String>.self, forKey: .model) ?? defaults.model
        effort = try container.decodeIfPresent(PerRunner<Effort>.self, forKey: .effort) ?? defaults.effort
        for runner in RunnerName.allCases {
            guard Self.isValidModelName(model[runner]) else {
                throw DecodingError.dataCorruptedError(forKey: .model, in: container, debugDescription: "Not a model name for \(runner): \(model[runner])")
            }
            guard Effort.choices(for: runner).contains(effort[runner]) else {
                throw DecodingError.dataCorruptedError(forKey: .effort, in: container, debugDescription: "\(runner) has no effort \(effort[runner].rawValue)")
            }
        }
    }

    /// `sources`는 저장할 때마다 파일이 바뀌지 않도록 정해진 순서로 쓴다.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(enabled, forKey: .enabled)
        try container.encode(runner, forKey: .runner)
        try container.encode(RealtimeSource.allCases.filter(sources.contains), forKey: .sources)
        try container.encode(cooldownMinutes, forKey: .cooldownMinutes)
        try container.encode(taskPollMinutes, forKey: .taskPollMinutes)
        try container.encode(notify, forKey: .notify)
        try container.encode(model, forKey: .model)
        try container.encode(effort, forKey: .effort)
        try container.encode(jevEnabled, forKey: .jevEnabled)
    }
}
