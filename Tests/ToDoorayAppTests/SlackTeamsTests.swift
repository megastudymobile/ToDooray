// Author: JunyoungJung · 2026-12-09
import Foundation
import Testing
@testable import ToDoorayApp

// Slack 앱 상태 파일에서 브리핑 설정의 워크스페이스에 맞는 팀 ID 찾기.

@Suite struct SlackTeamsTests {
    private let twoTeams = Data("""
    {"workspaces": {
      "TALPHA": {"id": "TALPHA", "domain": "alpha-dev", "name": "Alpha 개발", "url": "https://alpha-dev.slack.com/"},
      "TBETA": {"id": "TBETA", "domain": "beta", "name": "Beta", "url": "https://beta.slack.com/"}
    }}
    """.utf8)

    @Test func theWorkspaceSettingFindsItsTeamByDomainAddressOrName() {
        #expect(SlackTeams.teamID(workspace: "alpha-dev", rootState: twoTeams) == "TALPHA")
        #expect(SlackTeams.teamID(workspace: " Alpha-Dev.slack.com ", rootState: twoTeams) == "TALPHA")
        #expect(SlackTeams.teamID(workspace: "https://beta.slack.com/", rootState: twoTeams) == "TBETA")
        #expect(SlackTeams.teamID(workspace: "alpha 개발", rootState: twoTeams) == "TALPHA")
    }

    @Test func anEmptySettingUsesTheOnlyWorkspace() {
        let oneTeam = Data(#"{"workspaces": {"TONLY": {"domain": "only", "name": "Only"}}}"#.utf8)
        #expect(SlackTeams.teamID(workspace: "", rootState: oneTeam) == "TONLY")
        #expect(SlackTeams.teamID(workspace: "  ", rootState: twoTeams) == nil)
    }

    @Test func anUnknownWorkspaceOrUnreadableStateFindsNoTeam() {
        #expect(SlackTeams.teamID(workspace: "gamma", rootState: twoTeams) == nil)
        #expect(SlackTeams.teamID(workspace: "alpha-dev", rootState: Data("{}".utf8)) == nil)
        #expect(SlackTeams.teamID(workspace: "alpha-dev", rootState: Data("not json".utf8)) == nil)
    }

    @Test func theNewestStateFileIsReadFirstAndAMissingFileIsSkipped() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "SlackTeamsTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let old = folder.appending(path: "old.json")
        let new = folder.appending(path: "new.json")
        try Data(#"{"workspaces": {"TOLD": {"domain": "alpha-dev"}}}"#.utf8).write(to: old)
        try Data(#"{"workspaces": {"TNEW": {"domain": "alpha-dev"}}}"#.utf8).write(to: new)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000)], ofItemAtPath: old.path)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 2_000)], ofItemAtPath: new.path)

        let missing = folder.appending(path: "missing.json")
        #expect(SlackTeams.teamID(workspace: "alpha-dev", files: [missing, old, new]) == "TNEW")
        #expect(SlackTeams.teamID(workspace: "beta", files: [old, new]) == nil)
    }
}
