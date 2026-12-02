// Author: JunyoungJung · 2026-12-02
import Foundation

/// Everything the user chooses about briefings. Defaults match the old briefing's
/// `settings.py`.
///
/// The fields are plain values for the settings form to edit. Decoding is the gate: a file
/// with a value outside the allowed range fails to decode instead of being corrected, and
/// a missing key takes its default so an older file still reads.
public struct BriefingSettings: Hashable, Sendable {
    public static let fullIntervalChoices = [1, 2, 3, 4]

    public var workHours: WorkHours
    /// Hours between full briefings, one of `fullIntervalChoices`.
    public var fullIntervalHours: Int
    public var realtime: RealtimeSettings
    public var retention: Retention

    public init(
        workHours: WorkHours = .standard,
        fullIntervalHours: Int = 2,
        realtime: RealtimeSettings = RealtimeSettings(),
        retention: Retention = .standard
    ) {
        self.workHours = workHours
        self.fullIntervalHours = fullIntervalHours
        self.realtime = realtime
        self.retention = retention
    }
}

extension BriefingSettings: Codable {
    private enum CodingKeys: String, CodingKey {
        case workHours, fullIntervalHours, realtime, retention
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
    }
}

/// Sources the realtime watcher can poll. Slack is absent: the AI reads it through its own
/// connector during a full briefing.
public enum RealtimeSource: String, CaseIterable, Codable, Sendable {
    case chat, task, mail
}

/// What a realtime notification shows.
public enum NotifyStyle: String, CaseIterable, Codable, Sendable {
    /// The todo titles.
    case summary
    /// Only how many todos arrived.
    case count
}

/// How hard the runner thinks. `runnerDefault` passes no flag and keeps the runner's own
/// setting.
public enum Effort: String, CaseIterable, Codable, Sendable {
    case runnerDefault = ""
    case low, medium, high, xhigh, max

    /// Codex has no `xhigh` or `max`.
    public static func choices(for runner: RunnerName) -> [Effort] {
        switch runner {
        case .claude: allCases
        case .codex: [.runnerDefault, .low, .medium, .high]
        }
    }
}

/// One value for each runner.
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
    /// Quiet time after the last new item before a run starts. Within `minuteRange`.
    public var cooldownMinutes: Int
    /// How often changed tasks are polled. Within `minuteRange`.
    public var taskPollMinutes: Int
    public var notify: NotifyStyle
    /// An empty name keeps the runner's default model. Codex has no default here because
    /// the model names an account may use differ.
    public var model: PerRunner<String>
    public var effort: PerRunner<Effort>

    public init(
        enabled: Bool = false,
        runner: RunnerName = .claude,
        sources: Set<RealtimeSource> = [.chat, .task],
        cooldownMinutes: Int = 5,
        taskPollMinutes: Int = 10,
        notify: NotifyStyle = .summary,
        model: PerRunner<String> = PerRunner(claude: "opus", codex: ""),
        effort: PerRunner<Effort> = PerRunner(claude: .medium, codex: .medium)
    ) {
        self.enabled = enabled
        self.runner = runner
        self.sources = sources
        self.cooldownMinutes = cooldownMinutes
        self.taskPollMinutes = taskPollMinutes
        self.notify = notify
        self.model = model
        self.effort = effort
    }

    /// A model name goes to the runner as one argument, so a value that looks like an
    /// option or holds a space is refused. Empty means the runner's default.
    public static func isValidModelName(_ name: String) -> Bool {
        name.isEmpty || name.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._:\[\]-]{0,59}/) != nil
    }
}

extension RealtimeSettings: Codable {
    private enum CodingKeys: String, CodingKey {
        case enabled, runner, sources, cooldownMinutes, taskPollMinutes, notify, model, effort
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = RealtimeSettings()
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? defaults.enabled
        runner = try container.decodeIfPresent(RunnerName.self, forKey: .runner) ?? defaults.runner
        sources = try container.decodeIfPresent([RealtimeSource].self, forKey: .sources).map(Set.init) ?? defaults.sources
        notify = try container.decodeIfPresent(NotifyStyle.self, forKey: .notify) ?? defaults.notify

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

    /// `sources` is written in a fixed order so the file does not change on every save.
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
    }
}
