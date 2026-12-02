// Author: JunyoungJung · 2026-12-02
import Foundation

/// 앱에 함께 묶은 지시문과 스키마, 그리고 실행기가 표준 입력으로 읽을 글: 공통 규칙, 브리핑 종류별
/// 지시문, 입력 JSON 순서.
enum Prompt {
    /// 브리핑 종류별 `Prompts/` 안의 지시문 파일.
    static let kindFiles: [Briefing.Kind: String] = [
        .realtime: "realtime",
        .full: "full",
    ]

    static var schemaFile: URL? {
        Bundle.module.url(forResource: "briefing", withExtension: "json", subdirectory: "Prompts/schema")
    }

    /// Slack 연결 확인의 답 스키마.
    static var slackProbeSchemaFile: URL? {
        Bundle.module.url(forResource: "slack-probe", withExtension: "json", subdirectory: "Prompts/schema")
    }

    /// Slack 연결 확인 지시문. 공통 규칙은 브리핑용이라 붙이지 않는다.
    static var slackProbeInstructions: String? {
        resource("slack-probe")
    }

    /// 이 종류에 필요한 파일이 번들에 없으면 nil.
    static func instructions(for kind: Briefing.Kind) -> String? {
        guard let name = kindFiles[kind],
              let common = resource("common"),
              let specific = resource(name)
        else { return nil }
        return common + "\n\n" + specific
    }

    /// 실행기가 표준 입력으로 읽는 전체 글.
    static func standardInput(instructions: String, input: BriefingInput) throws -> Data {
        let json = String(decoding: try input.json(), as: UTF8.self)
        return Data("\(instructions)\n\n## 입력\n\n```json\n\(json)\n```\n".utf8)
    }

    private static func resource(_ name: String) -> String? {
        guard let url = Bundle.module.url(forResource: name, withExtension: "md", subdirectory: "Prompts") else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }
}
