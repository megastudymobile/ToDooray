// Author: JunyoungJung · 2026-12-02
import Briefing
import Foundation
import Testing
@testable import ToDoorayApp

private let legacyFixtures = URL(filePath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appending(path: "fixtures/briefing/legacy")

private func day(_ text: String) -> LocalDay { LocalDay(text)! }

private func time(_ text: String) -> ClockTime { ClockTime(text)! }

private func hours(_ start: String, _ end: String) -> DayHours {
    try! DayHours(start: time(start), end: time(end))
}

/// 테스트 하나가 쓰는 폴더. `TODOORAY_TEST_SCRATCH`가 있으면 그 아래에 만든다.
private func scratchFolder() throws -> URL {
    let base = ProcessInfo.processInfo.environment["TODOORAY_TEST_SCRATCH"].map { URL(filePath: $0) }
        ?? FileManager.default.temporaryDirectory
    let folder = base.appending(path: "settings-tests/\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

private func changedPreferences() throws -> BriefingPreferences {
    var preferences = BriefingPreferences(enabled: true, onboarded: true)
    preferences.settings.workHours = try WorkHours(days: [.tue: hours("08:00", "17:00"), .sat: hours("10:00", "12:00")])
    preferences.settings.fullIntervalHours = 3
    preferences.settings.retention = .days90
    preferences.settings.realtime.runner = .codex
    preferences.settings.realtime.sources = [.task]
    preferences.settings.realtime.effort.codex = .high
    preferences.settings.realtime.model.codex = "gpt-5.5"
    preferences.settings.slack = SlackSettings(enabled: false, workspace: "example")
    return preferences
}

@MainActor
@Suite struct BriefingPersistenceTests {
    @Test func systemBackendRoundTripsThroughUserDefaults() throws {
        let suite = "ToDoorayTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = SettingsStore(defaults: defaults, keychainService: suite)
        #expect(store.loadBriefing() == .off)
        #expect(store.loadBriefing().enabled == false)

        let preferences = try changedPreferences()
        store.saveBriefing(preferences)
        #expect(defaults.data(forKey: "briefing") != nil)
        // 새 저장소가 같은 묶음에서 다시 읽는다. 앱을 다시 실행한 것과 같다.
        #expect(SettingsStore(defaults: defaults, keychainService: suite).loadBriefing() == preferences)
    }

    @Test func systemBackendIgnoresAnUnreadableValue() throws {
        let suite = "ToDoorayTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set(Data(#"{"settings":{"fullIntervalHours":5}}"#.utf8), forKey: "briefing")
        #expect(SettingsStore(defaults: defaults, keychainService: suite).loadBriefing() == .off)
    }

    @Test func memoryBackendReadsTheConfigFileAndKeepsChangesInMemory() throws {
        let folder = try scratchFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let config = folder.appending(path: "config.json")
        try Data(#"""
        {"token": "fake", "briefing": {"enabled": true, "onboarded": true, "settings": {"fullIntervalHours": 4, "retention": "days7"}}}
        """#.utf8).write(to: config)

        let store = SettingsStore(environment: ["TODOORAY_CONFIG": config.path])
        let loaded = store.loadBriefing()
        #expect(loaded.enabled && loaded.onboarded)
        #expect(loaded.settings.fullIntervalHours == 4)
        #expect(loaded.settings.retention == .days7)

        let preferences = try changedPreferences()
        store.saveBriefing(preferences)
        #expect(store.loadBriefing() == preferences)
        // 파일은 그대로다.
        #expect(try String(contentsOf: config, encoding: .utf8).contains(#""fullIntervalHours": 4"#))
        // 다른 값은 그대로 남는다.
        #expect(store.load().token != nil)
    }

    @Test func memoryBackendWithoutABriefingKeyIsOff() throws {
        let folder = try scratchFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let config = folder.appending(path: "config.json")
        try Data(#"{"token": "fake"}"#.utf8).write(to: config)
        #expect(SettingsStore(environment: ["TODOORAY_CONFIG": config.path]).loadBriefing() == .off)
    }

    @Test func partialJSONFillsInDefaults() throws {
        let decoded = try JSONDecoder().decode(BriefingPreferences.self, from: Data(#"{"enabled": true}"#.utf8))
        #expect(decoded == BriefingPreferences(enabled: true, onboarded: false, settings: BriefingSettings()))
        #expect(decoded.status == .on(BriefingSettings()))
        #expect(BriefingPreferences.off.status == .off)

        // Slack 키가 일부만 있어도 나머지는 기본값이다.
        let slack = try JSONDecoder().decode(BriefingSettings.self, from: Data(#"{"slack": {"workspace": "example"}}"#.utf8))
        #expect(slack.slack == SlackSettings(enabled: true, workspace: "example"))
        let encoded = try JSONEncoder().encode(slack)
        #expect(try JSONDecoder().decode(BriefingSettings.self, from: encoded) == slack)
    }

    @Test func jevJudgingIsOffByDefaultAndInOldFiles() throws {
        #expect(!RealtimeSettings().jevEnabled)
        // Jev 판정 토글이 생기기 전에 저장한 실시간 설정.
        let old = try JSONDecoder().decode(RealtimeSettings.self, from: Data(#"{"enabled": true, "runner": "claude", "cooldownMinutes": 5}"#.utf8))
        #expect(old.enabled)
        #expect(!old.jevEnabled)

        var on = RealtimeSettings()
        on.jevEnabled = true
        let encoded = try JSONEncoder().encode(on)
        #expect(try JSONDecoder().decode(RealtimeSettings.self, from: encoded).jevEnabled)
    }
}

@Suite struct LegacyBriefingTests {
    private func parse(_ name: String) throws(LegacyBriefing.Problem) -> BriefingSettings {
        try LegacyBriefing.parse(try! Data(contentsOf: legacyFixtures.appending(path: name)))
    }

    @Test func theDefaultFileGivesTheAppDefaults() throws {
        var expected = BriefingSettings()
        expected.retention = .standard
        #expect(try parse("default.json") == expected)
    }

    @Test func weekdayOverridesAndEveryRealtimeKeyAreMapped() throws {
        let settings = try parse("weekday-overrides.json")
        #expect(settings.workHours.days == [
            .mon: hours("10:00", "19:00"),
            .tue: hours("10:00", "19:00"),
            .wed: hours("10:00", "19:00"),
            .thu: hours("10:00", "19:00"),
            .fri: hours("10:00", "17:00"),
            .sat: hours("11:00", "14:00"),
        ])
        #expect(settings.fullIntervalHours == 3)
        let realtime = settings.realtime
        #expect(realtime.enabled)
        #expect(realtime.runner == .codex)
        #expect(realtime.sources == [.task, .mail])
        #expect(realtime.cooldownMinutes == 15)
        #expect(realtime.taskPollMinutes == 30)
        #expect(realtime.notify == .count)
        #expect(realtime.model == PerRunner(claude: "opus", codex: "gpt-5.5"))
        #expect(realtime.effort == PerRunner(claude: .runnerDefault, codex: .high))
        // 기존 `slack_workspace`는 연결 탭의 워크스페이스 이름이 된다.
        #expect(settings.slack == SlackSettings(enabled: true, workspace: "example"))
        // 보관 기간은 기존 파일에 없어 기본값이다.
        #expect(settings.retention == .days30)
    }

    @Test func missingKeysUseTheOldDefaultsIncludingTheEarlyFriday() throws {
        let settings = try parse("partial.json")
        #expect(settings.workHours.days == [.tue: hours("09:30", "18:30"), .thu: hours("09:30", "18:30")])
        #expect(settings.realtime.enabled)
        #expect(settings.realtime.runner == .claude)

        let friday = try LegacyBriefing.parse(Data(#"{"work": {"days": ["fri"]}}"#.utf8))
        #expect(friday.workHours.days == [.fri: hours("09:30", "18:00")])
    }

    @Test(arguments: [
        ("bad-unknown-key.json", "`work`에 모르는 항목이 있습니다: lunch"),
        ("bad-end-before-start.json", "업무 끝 시각은 그날의 시작 시각보다 늦어야 합니다"),
        ("bad-effort.json", "`realtime.effort.codex`는 , low, medium, high 중 하나여야 합니다"),
        ("not-json.json", "JSON 형식이 아닙니다"),
    ])
    func badFilesAreRejectedWithTheOldMessage(_ name: String, _ message: String) {
        #expect(throws: LegacyBriefing.Problem(message: message)) { try parse(name) }
    }

    @Test func anEmptyOrMissingWorkspaceLeavesTheSlackDefaults() throws {
        #expect(try parse("default.json").slack == SlackSettings())
        #expect(try LegacyBriefing.parse(Data(#"{"slack_workspace": "  example  "}"#.utf8)).slack.workspace == "example")
        #expect(throws: LegacyBriefing.Problem(message: "`slack_workspace`는 문자열이어야 합니다")) {
            try LegacyBriefing.parse(Data(#"{"slack_workspace": 3}"#.utf8))
        }
    }

    @Test func numbersMustBePlainIntegers() {
        #expect(throws: LegacyBriefing.Problem.self) { try LegacyBriefing.parse(Data(#"{"full": {"interval_hours": true}}"#.utf8)) }
        #expect(throws: LegacyBriefing.Problem.self) { try LegacyBriefing.parse(Data(#"{"realtime": {"cooldown_minutes": 0}}"#.utf8)) }
        #expect(throws: LegacyBriefing.Problem.self) { try LegacyBriefing.parse(Data(#"{"realtime": {"enabled": 1}}"#.utf8)) }
        #expect(throws: LegacyBriefing.Problem.self) { try LegacyBriefing.parse(Data(#"{"version": 2}"#.utf8)) }
    }

    @Test func theFileLocationFollowsTheOldEnvironmentVariables() {
        let home = "/Users/someone"
        #expect(LegacyBriefing.settingsFile(environment: [:], home: home).path == "/Users/someone/.config/dooray/briefing.json")
        #expect(LegacyBriefing.settingsFile(environment: ["XDG_CONFIG_HOME": "/x"], home: home).path == "/x/dooray/briefing.json")
        #expect(LegacyBriefing.settingsFile(environment: ["XDG_CONFIG_HOME": ""], home: home).path == "/Users/someone/.config/dooray/briefing.json")
        #expect(LegacyBriefing.settingsFile(
            environment: ["XDG_CONFIG_HOME": "/x", "DOORAY_BRIEFING_SETTINGS": "~/b.json"], home: home
        ).path == "/Users/someone/b.json")
        #expect(LegacyBriefing.launchAgentFile(environment: [:], home: home).path
            == "/Users/someone/Library/LaunchAgents/net.megastudy.dooray-briefing.watch.plist")
    }

    @Test func readReportsAMissingFileAGoodFileAndABadFile() throws {
        let folder = try scratchFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let environment = ["XDG_CONFIG_HOME": folder.path]
        #expect(LegacyBriefing.read(environment: environment, home: "/nowhere") == .none)

        let file = folder.appending(path: "dooray/briefing.json")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: legacyFixtures.appending(path: "weekday-overrides.json"), to: file)
        guard case .imported(let settings) = LegacyBriefing.read(environment: environment, home: "/nowhere") else {
            Issue.record("expected an import")
            return
        }
        #expect(settings.fullIntervalHours == 3)

        try Data(#"{"work": {"days": []}}"#.utf8).write(to: file)
        #expect(LegacyBriefing.read(environment: environment, home: "/nowhere")
            == .ignored("기존 브리핑 설정 파일이 잘못돼 기본값으로 시작합니다: `work.days`에 근무 요일이 하나 이상 있어야 합니다"))
        // 읽기만 했다.
        #expect(try Data(contentsOf: file) == Data(#"{"work": {"days": []}}"#.utf8))
    }

    @Test func theOldWatcherIsFoundByItsPlist() throws {
        let folder = try scratchFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let home = folder.path
        #expect(!LegacyBriefing.hasOldWatcher(environment: [:], home: home))
        let plist = LegacyBriefing.launchAgentFile(environment: [:], home: home)
        try FileManager.default.createDirectory(at: plist.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: plist)
        #expect(LegacyBriefing.hasOldWatcher(environment: [:], home: home))
    }
}

@Suite struct RetentionChangeTests {
    private let today = day("2026-12-31")

    /// 오늘부터 31일 전까지 하루에 하나씩, 32개.
    private var available: [LocalDay] { (0...31).map { today.adding(days: -$0) }.sorted() }

    @Test func shrinkingFrom30To7DeletesEverythingOlderThan7Days() {
        let change = RetentionChange(from: .days30, to: .days7)
        #expect(change.isShrinking)
        let deleted = change.daysToDelete(available: available, today: today)
        #expect(deleted.count == 24)
        #expect(deleted.first == day("2026-11-30"))
        #expect(deleted.last == day("2026-12-23"))
        // 7일 전 파일은 남는다.
        #expect(!deleted.contains(day("2026-12-24")))
        #expect(change.confirmationTitle == "7일보다 오래된 기록이 지워집니다")
        #expect(change.confirmationMessage(deletingDays: 24) == "24일치 기록을 바로 지웁니다. 지운 기록은 되돌릴 수 없습니다.")
    }

    @Test func shrinkingToTodayKeepsOnlyToday() {
        let change = RetentionChange(from: .days30, to: .today)
        #expect(change.daysToDelete(available: available, today: today) == Array(available.dropLast()))
        #expect(change.confirmationTitle == "오늘 이전의 기록이 모두 지워집니다")
    }

    @Test(arguments: [(Retention.days7, Retention.days30), (.days30, .days30), (.days90, .year1), (.today, .days7)])
    func growingOrKeepingDeletesNothing(_ from: Retention, _ to: Retention) {
        let change = RetentionChange(from: from, to: to)
        #expect(!change.isShrinking)
        #expect(change.daysToDelete(available: available, today: today).isEmpty)
    }

    @Test func nothingOldEnoughStillAsksButSaysSo() {
        let change = RetentionChange(from: .year1, to: .days90)
        #expect(change.daysToDelete(available: available, today: today).isEmpty)
        #expect(change.confirmationMessage(deletingDays: 0) == "지금은 지울 기록이 없습니다. 앞으로 90일 동안만 보관합니다.")
    }
}

@Suite struct HoursDraftTests {
    @Test func theStandardHoursRoundTrip() throws {
        let draft = HoursDraft(.standard)
        #expect(draft[.sat] == HoursDraft.Day(isWorkDay: false, start: "09:30", end: "18:30"))
        #expect(try draft.validated().get() == .standard)
        #expect(draft.differsFromOthers(.fri))
        #expect(!draft.differsFromOthers(.mon))
        #expect(!draft.differsFromOthers(.sat))
    }

    @Test func theEndMustBeAfterTheStart() {
        var draft = HoursDraft(.standard)
        draft[.wed].end = "09:30"
        #expect(draft.problem(on: .wed) == .endNotAfterStart(.wed))
        #expect(draft.validated() == .failure(.endNotAfterStart(.wed)))
        #expect(HoursDraft.Problem.endNotAfterStart(.wed).message == "수요일 퇴근은 출근보다 늦어야 합니다")
    }

    @Test func onlyTheFieldsToFixAreMarked() {
        var draft = HoursDraft(.standard)
        #expect(draft.fieldsToFix(on: .mon).isEmpty)
        draft[.tue].end = "9시"
        #expect(draft.fieldsToFix(on: .tue) == [.end])
        draft[.tue].start = "아침"
        #expect(draft.fieldsToFix(on: .tue) == [.start, .end])
        draft[.wed].end = "08:00"
        #expect(draft.fieldsToFix(on: .wed) == [.end])
        // 쉬는 날은 칸을 보지 않는다.
        draft[.sun].start = "nonsense"
        #expect(draft.fieldsToFix(on: .sun).isEmpty)
    }

    @Test func atLeastOneWorkDay() {
        var draft = HoursDraft(.standard)
        for weekday in Weekday.allCases { draft[weekday].isWorkDay = false }
        #expect(draft.validated() == .failure(.noWorkDays))
    }

    @Test func timesMustBeHHMM() throws {
        var draft = HoursDraft(.standard)
        draft[.mon].start = "9:30"
        #expect(draft.validated() == .failure(.notATime(.mon)))
        draft[.mon].start = " 08:00 "
        #expect(try draft.validated().get().days[.mon] == hours("08:00", "18:30"))
    }

    @Test func aRestDayIgnoresItsFieldsAndANewWorkDayIsSaved() throws {
        var draft = HoursDraft(.standard)
        draft[.sun].start = "nonsense"
        #expect(draft.problem(on: .sun) == nil)
        draft[.sat].isWorkDay = true
        draft[.sat].start = "10:00"
        draft[.sat].end = "13:00"
        let saved = try draft.validated().get()
        #expect(saved.days[.sat] == hours("10:00", "13:00"))
        #expect(saved.days[.sun] == nil)
    }
}

@Suite struct BriefingTextTests {
    @Test func hoursAndRunTimesAreGroupedByConsecutiveEqualDays() throws {
        #expect(BriefingText.hoursLines(.standard) == ["월~목 09:30~18:30", "금 09:30~18:00"])
        let lines = BriefingText.runTimeLines(.standard, every: 2)
        #expect(lines.map(\.days) == ["월~금"])
        #expect(lines.map(\.times) == ["09:30 · 11:30 · 13:30 · 15:30 · 17:30"])
        #expect(BriefingText.runTimeSummary(.standard, every: 2) == "실행 시각 09:30, 11:30, 13:30, 15:30, 17:30")

        let split = try WorkHours(days: [.mon: hours("09:00", "18:00"), .wed: hours("09:00", "18:00"), .thu: hours("10:00", "12:00")])
        #expect(BriefingText.hoursLines(split) == ["월 09:00~18:00", "수 09:00~18:00", "목 10:00~12:00"])
        #expect(BriefingText.runTimeSummary(split, every: 4) == "실행 시각 월 09:00, 13:00, 17:00 / 수 09:00, 13:00, 17:00 / 목 10:00")
    }

    @Test func loginStatusShowsOnlyThePlan() {
        #expect(BriefingText.loginStatus(.loggedIn(plan: "max")) == "로그인됨 · Max")
        #expect(BriefingText.loginStatus(.loggedIn(plan: "ChatGPT")) == "로그인됨 · ChatGPT")
        #expect(BriefingText.loginStatus(.loggedIn(plan: nil)) == "로그인됨")
        #expect(BriefingText.loginStatus(.notInstalled) == "설치되지 않음")
        #expect(BriefingText.loginStatus(nil) == "확인 중…")
    }
}
