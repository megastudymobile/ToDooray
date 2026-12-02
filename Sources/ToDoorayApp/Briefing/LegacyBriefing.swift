// Author: JunyoungJung · 2026-12-02
import Briefing
import Foundation

/// 기존 브리핑(dooray-slack-briefing 저장소)이 남긴 파일 (정한 것 2).
///
/// - 설정 파일 `briefing.json`은 처음 켜기에서 한 번 읽어 값을 채운다. 그 뒤로는 앱 설정만 쓴다.
/// - 실시간 감시 LaunchAgent가 있으면 같은 건을 두 번 알릴 수 있다고 안내한다.
///
/// 두 파일 모두 읽기만 하고 절대 쓰지 않는다.
enum LegacyBriefing {
    /// 기존 감시를 끄는 명령. 기존 저장소 폴더에서 실행한다.
    static let turnOffCommand = "./setup.sh realtime --realtime off"
    static let launchAgentLabel = "net.megastudy.dooray-briefing.watch"

    /// 처음 켜기에서 기존 설정 파일을 읽은 결과.
    enum ReadResult: Equatable {
        /// 파일이 없다.
        case none
        case imported(BriefingSettings)
        /// 파일은 있지만 쓸 수 없다. 기본값으로 시작하고 이유를 보여 준다.
        case ignored(String)
    }

    /// 기존 `settings.py`의 `path()`와 같다: `DOORAY_BRIEFING_SETTINGS`가 있으면 그 파일,
    /// 없으면 `$XDG_CONFIG_HOME/dooray/briefing.json`, 그것도 없으면 `~/.config/dooray/briefing.json`.
    static func settingsFile(environment: [String: String], home: String) -> URL {
        if let chosen = environment["DOORAY_BRIEFING_SETTINGS"], !chosen.isEmpty {
            return URL(filePath: expandingTilde(chosen, home: home))
        }
        let configHome = environment["XDG_CONFIG_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? "\(home)/.config"
        return URL(filePath: expandingTilde(configHome, home: home))
            .appending(path: "dooray")
            .appending(path: "briefing.json")
    }

    /// `~/Library/LaunchAgents/net.megastudy.dooray-briefing.watch.plist`. 디버그 실행은
    /// `TODOORAY_LAUNCH_AGENTS`로 다른 폴더를 볼 수 있다.
    static func launchAgentFile(environment: [String: String], home: String) -> URL {
        var folder = URL(filePath: home).appending(path: "Library/LaunchAgents")
        #if DEBUG
        if let override = environment["TODOORAY_LAUNCH_AGENTS"], !override.isEmpty {
            folder = URL(filePath: override)
        }
        #endif
        return folder.appending(path: "\(launchAgentLabel).plist")
    }

    static func hasOldWatcher(environment: [String: String] = ProcessInfo.processInfo.environment, home: String = homeFolder()) -> Bool {
        FileManager.default.fileExists(atPath: launchAgentFile(environment: environment, home: home).path)
    }

    static func read(environment: [String: String] = ProcessInfo.processInfo.environment, home: String = homeFolder()) -> ReadResult {
        let file = settingsFile(environment: environment, home: home)
        let data: Data
        do {
            data = try Data(contentsOf: file)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return .none
        } catch {
            return .ignored("기존 브리핑 설정 파일을 읽지 못해 기본값으로 시작합니다.")
        }
        do throws(Problem) {
            return .imported(try parse(data))
        } catch {
            return .ignored("기존 브리핑 설정 파일이 잘못돼 기본값으로 시작합니다: \(error.message)")
        }
    }

    static func homeFolder() -> String {
        ProcessInfo.processInfo.environment["HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory()
    }

    private static func expandingTilde(_ path: String, home: String) -> String {
        path == "~" ? home : path.hasPrefix("~/") ? home + path.dropFirst() : path
    }
}

// MARK: - 파일 해석

extension LegacyBriefing {
    /// 사용자에게 보여 주는 이유. 기존 `settings.py`의 메시지와 같은 뜻이다.
    struct Problem: Error, Equatable {
        let message: String
    }

    private static let days = Weekday.allCases.map(\.rawValue)

    /// 기존 `settings.py`의 `parse()`를 옮겼다. 같은 파일을 받아들이고 같은 파일을 거절한다.
    /// 빠진 항목은 기존 기본값이고, 모르는 키는 오타로 보고 거절한다. `slack_workspace`는 연결 탭의
    /// Slack 워크스페이스 이름으로 옮긴다. Slack을 읽을지는 앱 기본값(읽음)이다.
    static func parse(_ data: Data) throws(Problem) -> BriefingSettings {
        guard let root = try? JSONSerialization.jsonObject(with: data) else {
            throw Problem(message: "JSON 형식이 아닙니다")
        }
        guard let root = root as? [String: Any] else { throw Problem(message: "최상위는 객체여야 합니다") }
        try rejectUnknown(root, allowed: ["version", "slack_workspace", "work", "full", "realtime"], where: nil)
        if let version = root["version"], number(version) != 1 {
            throw Problem(message: "`version`은 1이어야 합니다")
        }
        var settings = BriefingSettings()
        if let workspace = root["slack_workspace"] {
            guard let name = workspace as? String else { throw Problem(message: "`slack_workspace`는 문자열이어야 합니다") }
            settings.slack.workspace = name.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        settings.workHours = try workHours(section(root, "work", allowed: ["days", "start", "end", "start_by_day", "end_by_day"]))

        let full = try section(root, "full", allowed: ["interval_hours"])
        if let interval = full["interval_hours"] {
            guard let hours = number(interval), BriefingSettings.fullIntervalChoices.contains(hours) else {
                throw Problem(message: "`full.interval_hours`는 1, 2, 3, 4 중 하나여야 합니다")
            }
            settings.fullIntervalHours = hours
        }

        settings.realtime = try realtime(section(root, "realtime", allowed: [
            "enabled", "runner", "sources", "cooldown_minutes", "task_poll_minutes", "notify", "model", "effort",
        ]))
        return settings
    }

    private static func workHours(_ raw: [String: Any]) throws(Problem) -> WorkHours {
        var workDays: [Weekday] = [.mon, .tue, .wed, .thu, .fri]
        if let value = raw["days"] {
            workDays = try names(value, allowed: days, where: "work.days").compactMap(Weekday.init(rawValue:))
            guard !workDays.isEmpty else { throw Problem(message: "`work.days`에 근무 요일이 하나 이상 있어야 합니다") }
        }
        let start = try raw["start"].map { value throws(Problem) in try clock(value, where: "work.start") } ?? ClockTime(hour: 9, minute: 30)!
        let end = try raw["end"].map { value throws(Problem) in try clock(value, where: "work.end") } ?? ClockTime(hour: 18, minute: 30)!
        // 기존 기본값은 금요일만 18:00 퇴근이다. 키가 아예 없을 때만 쓴다.
        let startByDay = try byDay(raw["start_by_day"] ?? [String: Any](), where: "work.start_by_day")
        let endByDay = try byDay(raw["end_by_day"] ?? ["fri": "18:00"], where: "work.end_by_day")

        var result: [Weekday: DayHours] = [:]
        for day in workDays {
            do {
                result[day] = try DayHours(start: startByDay[day] ?? start, end: endByDay[day] ?? end)
            } catch {
                throw Problem(message: "업무 끝 시각은 그날의 시작 시각보다 늦어야 합니다")
            }
        }
        do {
            return try WorkHours(days: result)
        } catch {
            throw Problem(message: "`work.days`에 근무 요일이 하나 이상 있어야 합니다")
        }
    }

    private static func realtime(_ raw: [String: Any]) throws(Problem) -> RealtimeSettings {
        var realtime = RealtimeSettings()
        if let enabled = raw["enabled"] {
            guard let flag = boolean(enabled) else { throw Problem(message: "`realtime.enabled`는 true 또는 false여야 합니다") }
            realtime.enabled = flag
        }
        if let runner = raw["runner"] {
            let name = try choice(runner, RunnerName.allCases.map(\.rawValue), where: "realtime.runner")
            realtime.runner = RunnerName(rawValue: name)!
        }
        if let sources = raw["sources"] {
            let picked = try names(sources, allowed: RealtimeSource.allCases.map(\.rawValue), where: "realtime.sources")
            realtime.sources = Set(picked.compactMap(RealtimeSource.init(rawValue:)))
        }
        if let value = raw["cooldown_minutes"] {
            realtime.cooldownMinutes = try minutes(value, where: "realtime.cooldown_minutes")
        }
        if let value = raw["task_poll_minutes"] {
            realtime.taskPollMinutes = try minutes(value, where: "realtime.task_poll_minutes")
        }
        if let notify = raw["notify"] {
            let name = try choice(notify, NotifyStyle.allCases.map(\.rawValue), where: "realtime.notify")
            realtime.notify = NotifyStyle(rawValue: name)!
        }
        if let model = raw["model"] {
            for (runner, name) in try perRunner(model, where: "realtime.model") {
                guard let text = name as? String, RealtimeSettings.isValidModelName(text) else {
                    throw Problem(message: "`realtime.model.\(runner.rawValue)`는 모델 이름이어야 합니다. 도구의 기본 모델을 쓰려면 빈 글자로 둡니다")
                }
                realtime.model[runner] = text
            }
        }
        if let effort = raw["effort"] {
            for (runner, value) in try perRunner(effort, where: "realtime.effort") {
                let allowed = Effort.choices(for: runner).map(\.rawValue)
                let name = try choice(value, allowed, where: "realtime.effort.\(runner.rawValue)")
                realtime.effort[runner] = Effort(rawValue: name)!
            }
        }
        return realtime
    }

    // MARK: 값 검사

    private static func section(_ root: [String: Any], _ key: String, allowed: [String]) throws(Problem) -> [String: Any] {
        guard let value = root[key] else { return [:] }
        guard let object = value as? [String: Any] else { throw Problem(message: "`\(key)`는 객체여야 합니다") }
        try rejectUnknown(object, allowed: allowed, where: key)
        return object
    }

    private static func rejectUnknown(_ object: [String: Any], allowed: [String], where key: String?) throws(Problem) {
        let unknown = object.keys.filter { !allowed.contains($0) }.sorted()
        guard unknown.isEmpty else {
            let list = unknown.joined(separator: ", ")
            throw Problem(message: key.map { "`\($0)`에 모르는 항목이 있습니다: \(list)" } ?? "모르는 항목이 있습니다: \(list)")
        }
    }

    private static func clock(_ value: Any, where key: String) throws(Problem) -> ClockTime {
        guard let text = value as? String, let time = ClockTime(text) else {
            throw Problem(message: "`\(key)`는 \"09:30\" 같은 HH:MM 형식이어야 합니다")
        }
        return time
    }

    private static func byDay(_ value: Any, where key: String) throws(Problem) -> [Weekday: ClockTime] {
        guard let object = value as? [String: Any], object.keys.allSatisfy(days.contains) else {
            throw Problem(message: "`\(key)`의 키는 \(days.joined(separator: ", ")) 중 하나여야 합니다")
        }
        var result: [Weekday: ClockTime] = [:]
        for (name, time) in object {
            result[Weekday(rawValue: name)!] = try clock(time, where: "\(key).\(name)")
        }
        return result
    }

    private static func names(_ value: Any, allowed: [String], where key: String) throws(Problem) -> [String] {
        guard let list = value as? [Any] else { throw namesProblem(allowed, key) }
        let strings = list.compactMap { $0 as? String }
        guard strings.count == list.count, strings.allSatisfy(allowed.contains), Set(strings).count == strings.count else {
            throw namesProblem(allowed, key)
        }
        return strings
    }

    private static func namesProblem(_ allowed: [String], _ key: String) -> Problem {
        Problem(message: "`\(key)`는 \(allowed.joined(separator: ", ")) 중에서 겹치지 않게 고른 목록이어야 합니다")
    }

    private static func choice(_ value: Any, _ allowed: [String], where key: String) throws(Problem) -> String {
        guard let text = value as? String, allowed.contains(text) else {
            throw Problem(message: "`\(key)`는 \(allowed.joined(separator: ", ")) 중 하나여야 합니다")
        }
        return text
    }

    private static func minutes(_ value: Any, where key: String) throws(Problem) -> Int {
        guard let minutes = number(value), RealtimeSettings.minuteRange.contains(minutes) else {
            throw Problem(message: "`\(key)`는 1~120 사이의 정수(분)여야 합니다")
        }
        return minutes
    }

    private static func perRunner(_ value: Any, where key: String) throws(Problem) -> [(RunnerName, Any)] {
        guard let object = value as? [String: Any] else {
            throw Problem(message: "`\(key)`의 키는 claude, codex 중 하나여야 합니다")
        }
        var result: [(RunnerName, Any)] = []
        for (name, item) in object {
            guard let runner = RunnerName(rawValue: name) else {
                throw Problem(message: "`\(key)`의 키는 claude, codex 중 하나여야 합니다")
            }
            result.append((runner, item))
        }
        return result.sorted { $0.0.rawValue < $1.0.rawValue }
    }

    /// JSON 정수. `true`·`false`와 `2.0` 같은 소수 표기는 정수가 아니다. 기존 파이썬 검사도 bool을
    /// 거절한다.
    private static func number(_ value: Any) -> Int? {
        guard let number = value as? NSNumber, !isBoolean(number), !CFNumberIsFloatType(number) else { return nil }
        return number.intValue
    }

    private static func boolean(_ value: Any) -> Bool? {
        guard let number = value as? NSNumber, isBoolean(number) else { return nil }
        return number.boolValue
    }

    private static func isBoolean(_ number: NSNumber) -> Bool {
        CFGetTypeID(number) == CFBooleanGetTypeID()
    }
}
