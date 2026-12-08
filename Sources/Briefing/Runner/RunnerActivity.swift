// Author: JunyoungJung · 2026-12-08
import Foundation

/// 실행기가 일하는 동안 표준 출력으로 알려 오는 진행. 브리핑 진행 표시가 단계를 넘기는 데 쓴다.
///
/// 실행기는 모은 입력을 받은 뒤 Slack을 읽고(읽게 했다면) 답을 쓴다. 두 일의 경계는 출력에 드러난
/// 도구 호출로만 알 수 있다. 진행 표시는 이 신호가 오지 않아도 틀리지 않도록, 신호를 받으면 앞으로만
/// 넘긴다(`RunProgress.apply`).
public enum RunnerActivity: Equatable, Sendable {
    /// Slack 읽기 도구를 한 번 불렀다.
    case readSlack
    /// Slack이 아닌 도구를 불렀거나 답을 쓰기 시작했다. 수집을 마치고 분석에 들어갔다는 뜻이다.
    case analyzing
}

extension RunnerActivity {
    /// Claude `--output-format stream-json --verbose`의 한 줄. 2026-12-08 확인: 도구 호출은
    /// `assistant` 메시지의 `content[]`에 `tool_use`로 오고, Slack 도구 이름은
    /// `mcp__claude_ai_Slack__slack_*`이다. 스키마 답은 `StructuredOutput` 도구 호출로 낸다.
    static func claude(_ line: Data) -> [RunnerActivity] {
        guard let event = jsonObject(line), event["type"] as? String == "assistant",
              let message = event["message"] as? [String: Any],
              let content = message["content"] as? [[String: Any]]
        else { return [] }
        return content.compactMap { item in
            guard item["type"] as? String == "tool_use", let name = item["name"] as? String else { return nil }
            return isSlack(name) ? .readSlack : .analyzing
        }
    }

    /// Codex `exec --json`의 한 줄. 사건은 `item.started`·`item.completed`이고 항목 종류는
    /// `item.type`이다. MCP 도구 호출(`mcp_tool_call`)의 서버·도구 이름 필드는 실제 출력으로 확인하지
    /// 못해 이름이 든 문자열 값을 모두 본다. 같은 호출을 두 번 세지 않도록 끝난 항목만 센다.
    static func codex(_ line: Data) -> [RunnerActivity] {
        guard let event = jsonObject(line), event["type"] as? String == "item.completed",
              let item = event["item"] as? [String: Any]
        else { return [] }
        switch item["type"] as? String {
        case "mcp_tool_call":
            let names = item.values.compactMap { $0 as? String }
            return names.contains(where: isSlack) ? [.readSlack] : []
        case "agent_message":
            return [.analyzing]
        default:
            return []
        }
    }

    private static func isSlack(_ name: String) -> Bool {
        name.localizedCaseInsensitiveContains("slack")
    }

    private static func jsonObject(_ line: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: line)) as? [String: Any]
    }
}
