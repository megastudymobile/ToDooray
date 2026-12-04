// Author: JunyoungJung · 2026-12-02
import Foundation

/// 받은편지함 확인 한 번의 결과. 기존 브리핑의 `collect_dooray.py mail`과 같은 모양이다.
public struct MailScan: Hashable, Sendable {
    /// 받은편지함의 UIDVALIDITY. ASCII 숫자 문자열이다. 이 값이 바뀌면 예전 메일 ID는 쓸 수 없다.
    public let uidValidity: String
    /// `since` 이후에 받은 메일. 최근에 받은 순이다.
    public let messages: [MailMessage]
    /// `since` 이후 메일을 빠짐없이 봤는지. 한 번에 보는 최대 수(`MailClient.scanLimit`)를 넘으면
    /// false이고, 오래된 쪽을 다 보지 못한 것이다.
    public let complete: Bool
    public let since: Date
    public let checkedAt: Date

    public init(uidValidity: String, messages: [MailMessage], complete: Bool, since: Date, checkedAt: Date) {
        self.uidValidity = uidValidity
        self.messages = messages
        self.complete = complete
        self.since = since
        self.checkedAt = checkedAt
    }
}

/// 메일 한 통의 목록 정보. 본문은 `body`에, 읽었을 때만 있다.
public struct MailMessage: Hashable, Sendable {
    /// 이 메일을 읽은 받은편지함의 UIDVALIDITY. 메일 ID는 `uidValidity:uid`다.
    public let uidValidity: String
    public let uid: String
    /// 서버가 메일을 받은 시각(IMAP INTERNALDATE).
    public let receivedAt: Date
    /// 보낸 사람 한 명. `이름 <주소>` 또는 주소만. 알 수 없으면 빈 문자열.
    public let from: String
    public let subject: String
    /// 사용자가 이미 읽은 메일인지(`\Seen`). 앱은 이 표시를 바꾸지 않는다.
    public let seen: Bool
    public let body: MailBody?

    public init(uidValidity: String, uid: String, receivedAt: Date, from: String, subject: String, seen: Bool, body: MailBody? = nil) {
        self.uidValidity = uidValidity
        self.uid = uid
        self.receivedAt = receivedAt
        self.from = from
        self.subject = subject
        self.seen = seen
        self.body = body
    }

    /// 같은 메일에 본문만 바꾼 것.
    public func with(body: MailBody?) -> MailMessage {
        MailMessage(uidValidity: uidValidity, uid: uid, receivedAt: receivedAt, from: from, subject: subject, seen: seen, body: body)
    }
}

/// 메일 본문의 앞부분. 일반 텍스트 파트를 먼저 쓰고, 없으면 HTML 파트에서 화면에 보이는 글자만
/// 남긴다. 링크 주소, 스크립트, 스타일, 첨부 파일은 버린다.
public struct MailBody: Hashable, Sendable {
    /// 본문을 남기는 최대 글자 수. 기존 브리핑의 `get` 모드와 같다.
    public static let characterLimit = 2_800

    public let uid: String
    public let text: String
    /// HTML 파트에서 만든 글인지.
    public let fromHTML: Bool
    /// 글자 수 한도나 내려받은 크기 한도에 걸려 뒷부분을 버렸는지.
    public let truncated: Bool

    public init(uid: String, text: String, fromHTML: Bool, truncated: Bool) {
        self.uid = uid
        self.text = text
        self.fromHTML = fromHTML
        self.truncated = truncated
    }
}

/// 메일을 읽지 못한 이유. 비밀번호나 서버가 돌려준 글은 담지 않는다.
public enum MailError: Error, Sendable, Equatable {
    /// 서버가 주소와 비밀번호를 받지 않았다. IMAP 사용이 꺼졌거나 비밀번호가 틀렸다.
    case authFailed
    /// 서버에 연결하지 못했다: 주소를 찾지 못함, 연결 거부, TLS 실패, 네트워크 없음.
    case unreachable
    /// 연결한 뒤 응답이 정해진 시간 안에 오지 않았다.
    case timedOut
    /// 서버가 명령을 거절했다. 값은 명령 이름이다(예: `EXAMINE`).
    case refused(String)
    /// 응답을 IMAP 문법으로 읽지 못했다. 값은 무엇을 읽다 멈췄는지다.
    case malformed(String)
    /// 받은편지함의 UIDVALIDITY가 바뀌어 예전 메일 ID를 쓸 수 없다.
    case staleUIDValidity
    case cancelled

    /// 로그와 콘솔에 쓰는 이름.
    public var name: String {
        switch self {
        case .authFailed: "authFailed"
        case .unreachable: "unreachable"
        case .timedOut: "timedOut"
        case .refused: "refused"
        case .malformed: "malformed"
        case .staleUIDValidity: "staleUIDValidity"
        case .cancelled: "cancelled"
        }
    }
}
