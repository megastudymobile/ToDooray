// Author: JunyoungJung · 2026-12-02
import DooraySync
import Foundation

/// 감시기와 전체 브리핑이 메일을 읽는 길. `MailClient`가 따른다. 앱은 메일 계정이 저장돼 있고
/// "메일을 브리핑에 포함"이 켜져 있을 때만 넘긴다.
public protocol MailSource: Sendable {
    /// `since` 뒤에 받은 메일. 최근 메일 몇 통은 본문까지 읽는다.
    func scanMail(since: Date, now: Date) async throws(MailError) -> MailScan
}

extension MailClient: MailSource {
    /// 본문을 읽는 최근 메일 수. 기존 브리핑의 `get` 모드가 한 번에 받던 수와 같다.
    public static let bodiesPerScan = 5

    public func scanMail(since: Date, now: Date) async throws(MailError) -> MailScan {
        try await collect(since: since, now: now, bodyLimit: Self.bodiesPerScan)
    }
}
