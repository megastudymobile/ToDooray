// Author: JunyoungJung · 2026-12-09
import Foundation

/// 브리핑 설정의 Slack 워크스페이스가 Slack 앱에서 어느 팀(`T…`)인지 찾는다. Slack 앱 주소
/// (`slack://channel?team=…`)를 만들 때 쓴다.
///
/// Slack 앱은 로그인한 워크스페이스를 `root-state.json`의 `workspaces`에
/// `{ 팀 ID: { domain, name, … } }`로 적어 둔다(2026-12-09 이 Mac에서 확인).
/// 공개 형식이 아니므로 읽지 못하거나 맞는 팀이 없으면 nil을 돌려주고, 부르는 쪽은 웹 주소로 연다.
enum SlackTeams {
    /// Slack 앱의 상태 파일 위치. 직접 내려받은 앱과 App Store 앱이 서로 다른 곳에 쓴다.
    static var stateFiles: [URL] {
        let library = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library")
        return [
            library.appending(path: "Application Support/Slack/storage/root-state.json"),
            library.appending(path: "Containers/com.tinyspeck.slackmacgap/Data/Library/Application Support/Slack/storage/root-state.json"),
        ]
    }

    /// 이 Mac의 Slack 앱에서 워크스페이스의 팀 ID를 찾는다. 상태 파일은 최근에 바뀐 것부터 본다.
    static func teamID(workspace: String, files: [URL] = stateFiles) -> String? {
        let newestFirst = files
            .compactMap { file -> (url: URL, modified: Date)? in
                let values = try? file.resourceValues(forKeys: [.contentModificationDateKey])
                guard let modified = values?.contentModificationDate else { return nil }
                return (file, modified)
            }
            .sorted { $0.modified > $1.modified }
        for file in newestFirst {
            guard let data = try? Data(contentsOf: file.url) else { continue }
            if let id = teamID(workspace: workspace, rootState: data) { return id }
        }
        return nil
    }

    /// 상태 파일 내용에서 워크스페이스의 팀 ID를 찾는다. 설정값은 `example`, `example.slack.com`,
    /// `https://example.slack.com/`, 워크스페이스 이름 중 무엇이어도 된다. 설정이 비어 있으면
    /// 워크스페이스가 하나뿐일 때만 그 팀을 고른다.
    static func teamID(workspace: String, rootState: Data) -> String? {
        guard let state = try? JSONDecoder().decode(RootState.self, from: rootState) else { return nil }
        let teams = state.workspaces.map { id, team in (id: id, team: team) }
        let wanted = normalized(workspace)
        if wanted.isEmpty {
            return teams.count == 1 ? teams[0].id : nil
        }
        if let byDomain = teams.first(where: { $0.team.domain?.lowercased() == wanted }) {
            return byDomain.id
        }
        let name = workspace.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return teams.first(where: { $0.team.name?.lowercased() == name })?.id
    }

    /// 설정값에서 워크스페이스 domain만 남긴다. `https://example.slack.com/` → `example`.
    static func normalized(_ workspace: String) -> String {
        var value = workspace.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for scheme in ["https://", "http://"] where value.hasPrefix(scheme) {
            value.removeFirst(scheme.count)
        }
        while value.hasSuffix("/") { value.removeLast() }
        if value.hasSuffix(".slack.com") { value.removeLast(".slack.com".count) }
        return value
    }

    private struct RootState: Decodable {
        let workspaces: [String: Team]
    }

    private struct Team: Decodable {
        let domain: String?
        let name: String?
    }
}
