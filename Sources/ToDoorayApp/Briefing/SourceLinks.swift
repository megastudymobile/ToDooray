// Author: JunyoungJung · 2026-12-08
import Briefing
import Foundation

/// 브리핑 카드의 원문 주소. 참조(`ItemRef`)의 ID로만 만들고, AI가 쓴 주소는 쓰지 않는다.
///
/// 2026-12-08 실제로 열어 확인한 범위:
/// - 업무: 업무 화면이 열린다.
/// - 메신저: 대화방이 열린다. 주소에 메시지 ID를 넣지만 그 메시지 위치로 옮겨 가는 것은 확인하지 못했다.
/// - Slack: 워크스페이스 주소를 몰라도 되는 `app_redirect`로 채널을 연다(Slack 공식 문서의 형식).
///   이 주소는 브라우저를 거쳐 앱으로 넘어간다.
/// - 메일: 원문을 여는 주소가 없다.
///
/// 2026-12-09 추가 확인: `slack://channel?team=<팀 ID>&id=<채널 ID>`는 브라우저 없이 Slack 앱의
/// 그 채널을 연다. 팀 ID는 `SlackTeams`가 찾는다.
enum SourceLinks {
    /// 두레이 메신저 앱이 받는 주소의 scheme. 앱의 Info.plist `CFBundleURLSchemes`에 있다.
    static let messengerAppScheme = "dooray-messenger-pubo"
    /// Slack 앱이 받는 주소의 scheme.
    static let slackAppScheme = "slack"

    /// 참조 하나의 원문 웹 주소. Dooray 주소(`doorayWeb`)를 설정하기 전에는 Dooray 항목의 주소가 없다.
    static func url(for ref: ItemRef, doorayWeb: URL?) -> URL? {
        switch ref {
        case .task(let postID), .comment(let postID, _):
            // 참조에 프로젝트 ID가 없으므로 프로젝트 없는 업무 주소를 쓴다.
            return doorayWeb?.appending(path: "project/tasks/\(postID)")
        case .chat(let roomID, let messageID):
            return doorayWeb?.appending(path: "messenger/channel/\(roomID)/log/\(messageID)")
        case .slack(let channelID, _):
            var components = URLComponents(string: "https://slack.com/app_redirect")
            components?.queryItems = [URLQueryItem(name: "channel", value: channelID)]
            return components?.url
        case .mail:
            return nil
        }
    }

    /// 두레이 메신저 웹 주소인가.
    static func isMessenger(_ url: URL) -> Bool {
        url.scheme == "https" && url.path.hasPrefix("/messenger/")
    }

    /// 메신저 웹 주소를 두레이 메신저 앱 주소로 바꾼다. 앱은 이 주소의 도메인과 경로로 웹 화면을 열고,
    /// `memberId`가 로그인한 사람과 다르면 열지 않는다. 메신저 주소가 아니면 nil.
    static func messengerAppURL(for webURL: URL, memberID: String) -> URL? {
        guard isMessenger(webURL), var components = URLComponents(url: webURL, resolvingAgainstBaseURL: false) else { return nil }
        components.scheme = messengerAppScheme
        components.queryItems = [URLQueryItem(name: "memberId", value: memberID)]
        return components.url
    }

    /// `url(for:doorayWeb:)`가 만든 Slack 웹 주소인가.
    static func isSlack(_ url: URL) -> Bool {
        url.scheme == "https" && url.host == "slack.com" && url.path == "/app_redirect"
    }

    /// Slack 웹 주소를 Slack 앱 주소로 바꾼다. Slack 주소가 아니거나 채널 ID가 없으면 nil.
    static func slackAppURL(for webURL: URL, teamID: String) -> URL? {
        guard isSlack(webURL),
              let channelID = URLComponents(url: webURL, resolvingAgainstBaseURL: false)?
                  .queryItems?.first(where: { $0.name == "channel" })?.value,
              !channelID.isEmpty
        else { return nil }
        var components = URLComponents()
        components.scheme = slackAppScheme
        components.host = "channel"
        components.queryItems = [URLQueryItem(name: "team", value: teamID), URLQueryItem(name: "id", value: channelID)]
        return components.url
    }
}
