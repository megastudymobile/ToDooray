// Author: JunyoungJung · 2026-12-02
import Foundation
import Testing
@testable import Briefing

/// Codex로 Slack을 읽는 것은 사용자가 경고를 보고 켰을 때만이다.
struct SlackSettingsTests {
    @Test func claudeReadsSlackWhenIncluded() {
        #expect(SlackSettings().reads(with: .claude))
    }

    @Test func codexDoesNotReadSlackUntilTheUserAllowsIt() {
        #expect(!SlackSettings().reads(with: .codex))
        #expect(SlackSettings(allowCodex: true).reads(with: .codex))
    }

    @Test func noRunnerReadsSlackWhenItIsExcluded() {
        let off = SlackSettings(enabled: false, allowCodex: true)
        #expect(!off.reads(with: .claude))
        #expect(!off.reads(with: .codex))
    }

    @Test func olderSettingsWithoutTheFlagKeepCodexOff() throws {
        let json = Data(#"{"enabled": true, "workspace": "예시"}"#.utf8)
        let decoded = try JSONDecoder().decode(SlackSettings.self, from: json)
        #expect(decoded.workspace == "예시")
        #expect(!decoded.allowCodex)
    }

    @Test func theFlagSurvivesAStoreRoundTrip() throws {
        var settings = BriefingSettings()
        settings.slack.allowCodex = true
        let decoded = try JSONDecoder().decode(BriefingSettings.self, from: JSONEncoder().encode(settings))
        #expect(decoded.slack.allowCodex)
    }
}
