// Author: JunyoungJung · 2026-12-02
import Foundation
import Testing
@testable import Briefing

/// `fixtures/briefing/schedule.json`. Expected values come from the old briefing's
/// behavior, not from this code.
private struct ScheduleFixture: Decodable {
    let timeZone: String
    let workHours: [String: WorkHours]
    let isWorkTime: [WorkTimeCase]
    let previousWorkEnd: [PreviousEndCase]
    let fullRunTimes: [RunTimesCase]
    let invalidClocks: [String]
    let validClocks: [String]

    static let file = fixturesRoot.appending(path: "schedule.json")

    static func load() throws -> ScheduleFixture {
        try JSONDecoder().decode(ScheduleFixture.self, from: Data(contentsOf: file))
    }

    func hours(_ name: String) throws -> WorkHours {
        name == "standard" ? .standard : try #require(workHours[name], "no work hours named \(name)")
    }

    func zone() throws -> TimeZone {
        try #require(TimeZone(identifier: timeZone))
    }
}

struct WorkTimeCase: Decodable, Sendable, CustomStringConvertible {
    let name: String
    let workHours: String
    let at: String
    let expect: Bool
    var description: String { name }
}

struct PreviousEndCase: Decodable, Sendable, CustomStringConvertible {
    let name: String
    let workHours: String
    let at: String
    let expect: String
    var description: String { name }
}

struct RunTimesCase: Decodable, Sendable, CustomStringConvertible {
    let name: String
    let workHours: String
    let weekday: Weekday
    let everyHours: Int
    let expect: [String]
    var description: String { name }
}

/// A work hours object the app must refuse, kept as JSON text.
struct RejectedCase: Sendable, CustomStringConvertible {
    let name: String
    let json: Data
    var description: String { name }

    static func load() throws -> [RejectedCase] {
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: ScheduleFixture.file)) as? [String: Any]
        let rows = try #require(object?["rejectedWorkHours"] as? [[String: Any]])
        return try rows.map { row in
            RejectedCase(name: try #require(row["name"] as? String),
                         json: try JSONSerialization.data(withJSONObject: try #require(row["workHours"])))
        }
    }
}

@Suite struct WorkHoursTests {
    @Test(arguments: try ScheduleFixture.load().isWorkTime)
    func isWorkTime(_ c: WorkTimeCase) throws {
        let fixture = try ScheduleFixture.load()
        #expect(try fixture.hours(c.workHours).isWorkTime(at(c.at), in: fixture.zone()) == c.expect)
    }

    @Test(arguments: try ScheduleFixture.load().previousWorkEnd)
    func previousWorkEnd(_ c: PreviousEndCase) throws {
        let fixture = try ScheduleFixture.load()
        #expect(try fixture.hours(c.workHours).previousWorkEnd(before: at(c.at), in: fixture.zone()) == at(c.expect))
    }

    @Test(arguments: try ScheduleFixture.load().fullRunTimes)
    func fullRunTimes(_ c: RunTimesCase) throws {
        let fixture = try ScheduleFixture.load()
        let times = try fixture.hours(c.workHours).fullRunTimes(on: c.weekday, every: c.everyHours)
        #expect(times.map(\.description) == c.expect)
    }

    @Test(arguments: try RejectedCase.load())
    func refusesInvalidWorkHours(_ c: RejectedCase) {
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(WorkHours.self, from: c.json) }
    }

    @Test func refusesInvalidHoursWhenBuiltInCode() throws {
        #expect(throws: ScheduleError.noWorkDays) { try WorkHours(days: [:]) }
        let nine = try #require(ClockTime("09:00"))
        #expect(throws: ScheduleError.endNotAfterStart(start: nine, end: nine)) { try DayHours(start: nine, end: nine) }
    }

    @Test func roundTripsThroughJSON() throws {
        let data = try JSONEncoder().encode(WorkHours.standard)
        #expect(try JSONDecoder().decode(WorkHours.self, from: data) == .standard)
        let fixture = try ScheduleFixture.load()
        for hours in fixture.workHours.values {
            #expect(try JSONDecoder().decode(WorkHours.self, from: JSONEncoder().encode(hours)) == hours)
        }
    }
}

@Suite struct ClockTimeTests {
    @Test(arguments: try ScheduleFixture.load().invalidClocks)
    func refusesAnythingButHHMM(_ text: String) {
        #expect(ClockTime(text) == nil)
    }

    @Test(arguments: try ScheduleFixture.load().validClocks)
    func readsHHMM(_ text: String) throws {
        #expect(try #require(ClockTime(text)).description == text)
    }
}

@Suite struct BriefingSettingsTests {
    @Test func defaultsMatchTheOldBriefing() {
        let settings = BriefingSettings()
        #expect(settings.workHours.days[.mon] == (try? DayHours(start: ClockTime("09:30")!, end: ClockTime("18:30")!)))
        #expect(settings.workHours.days[.fri] == (try? DayHours(start: ClockTime("09:30")!, end: ClockTime("18:00")!)))
        #expect(settings.workHours.days[.sat] == nil && settings.workHours.days[.sun] == nil)
        #expect(settings.fullIntervalHours == 2)
        #expect(settings.retention == .days30)
        let realtime = settings.realtime
        #expect(!realtime.enabled && realtime.runner == .claude && realtime.sources == [.chat, .task])
        #expect(realtime.cooldownMinutes == 5 && realtime.taskPollMinutes == 10 && realtime.notify == .summary)
        #expect(realtime.model == PerRunner(claude: "opus", codex: ""))
        #expect(realtime.effort == PerRunner(claude: .medium, codex: .medium))
    }

    @Test func roundTripsWithExplicitKeys() throws {
        var settings = BriefingSettings(fullIntervalHours: 3, retention: .days90)
        settings.realtime.enabled = true
        settings.realtime.sources = [.mail, .chat]
        settings.realtime.model[.codex] = "gpt-5.1-codex"
        settings.realtime.effort[.claude] = .runnerDefault
        let data = try encodeJSON(settings)
        #expect(try decodeJSON(BriefingSettings.self, from: data) == settings)

        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains(#""fullIntervalHours":3"#))
        #expect(text.contains(#""retention":"days90""#))
        #expect(text.contains(#""sources":["chat","mail"]"#))
        #expect(text.contains(#""effort":{"claude":"","codex":"medium"}"#))
        #expect(text.contains(#""workHours":{"days":{"fri":{"end":"18:00","start":"09:30"}"#))
    }

    @Test func missingKeysTakeTheirDefaults() throws {
        #expect(try decodeJSON(BriefingSettings.self, from: "{}") == BriefingSettings())
        let partial = try decodeJSON(BriefingSettings.self, from: #"{"realtime":{"enabled":true}}"#)
        #expect(partial.realtime.enabled && partial.realtime.cooldownMinutes == 5)
    }

    @Test(arguments: [
        #"{"fullIntervalHours":5}"#,
        #"{"fullIntervalHours":0}"#,
        #"{"retention":"forever"}"#,
        #"{"workHours":{"days":{}}}"#,
        #"{"realtime":{"sources":["sms"]}}"#,
        #"{"realtime":{"sources":["slack"]}}"#,
        #"{"realtime":{"runner":"gemini"}}"#,
        #"{"realtime":{"notify":"all"}}"#,
        #"{"realtime":{"cooldownMinutes":0}}"#,
        #"{"realtime":{"taskPollMinutes":121}}"#,
        #"{"realtime":{"model":{"claude":"--dangerously-skip-permissions","codex":""}}}"#,
        #"{"realtime":{"model":{"claude":"opus 4","codex":""}}}"#,
        #"{"realtime":{"model":{"claude":"opus"}}}"#,
        #"{"realtime":{"effort":{"claude":"medium","codex":"max"}}}"#,
        #"{"realtime":{"effort":{"claude":"medium","codex":"xhigh"}}}"#,
        #"{"realtime":{"effort":"medium"}}"#,
    ])
    func refusesValuesOutsideTheirRange(_ json: String) {
        #expect(throws: DecodingError.self) { try decodeJSON(BriefingSettings.self, from: json) }
    }

    @Test func modelNamesAreOneSafeArgument() {
        for good in ["", "opus", "claude-sonnet-4-5", "gpt-5.1-codex", "opus[1m]", "us.anthropic.claude:0"] {
            #expect(RealtimeSettings.isValidModelName(good), "\(good)")
        }
        for bad in ["-m", "--model", "opus 4", "opus;rm", String(repeating: "a", count: 61)] {
            #expect(!RealtimeSettings.isValidModelName(bad), "\(bad)")
        }
    }
}
