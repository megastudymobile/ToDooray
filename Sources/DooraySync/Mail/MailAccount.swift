// Author: JunyoungJung · 2026-12-02
import Foundation

/// Dooray 메일의 IMAP 계정. 비밀번호는 Dooray 로그인 비밀번호가 아니라 Dooray 메일 설정에서 IMAP
/// 사용을 켜고 만든 별도 비밀번호다. 키체인에만 저장한다(`MailPasswordStore`).
public struct MailAccount: Sendable, Hashable {
    public static let standardHost = "imap.dooray.com"
    public static let standardPort = 993

    public let address: String
    public let password: MailPassword
    public let host: String
    public let port: Int

    /// 값이 하나라도 형식에 맞지 않으면 nil. 검사 규칙은 `Problem`을 돌려주는 `check`와 같다.
    public init?(address: String, password: MailPassword, host: String = standardHost, port: Int = standardPort) {
        guard Self.check(address: address, host: host, port: port) == nil else { return nil }
        self.address = address.trimmingCharacters(in: .whitespaces)
        self.password = password
        self.host = host.trimmingCharacters(in: .whitespaces)
        self.port = port
    }

    /// 설정 화면이 고칠 곳을 알려 주는 이유.
    public enum Problem: Equatable, Sendable {
        case address
        case host
        case port
    }

    /// 주소는 `이름@도메인` 하나, 서버는 영문·숫자·점·하이픈으로 된 253자 이하, 포트는 1~65535다.
    public static func check(address: String, host: String, port: Int) -> Problem? {
        let address = address.trimmingCharacters(in: .whitespaces)
        let host = host.trimmingCharacters(in: .whitespaces)
        if address.count > 320 || address.wholeMatch(of: /[^\s@]+@[^\s@]+\.[^\s@]+/) == nil { return .address }
        if address.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7f }) { return .address }
        if host.isEmpty || host.count > 253 || host.wholeMatch(of: /[A-Za-z0-9.\-]+/) == nil { return .host }
        if !(1...65535).contains(port) { return .port }
        return nil
    }
}

/// IMAP 비밀번호. `APIToken`처럼 글로 바꾸면 늘 가려져, 문자열 보간·`print`·`dump`·로그로 새지
/// 않는다. 원래 값은 `reveal()`로만 꺼낸다.
public struct MailPassword: Sendable, Hashable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    private let secret: String

    /// 비었거나 줄바꿈·제어 문자가 있으면 nil. IMAP 명령 한 줄에 들어가야 하기 때문이다. 앞뒤 공백도
    /// 비밀번호의 일부일 수 있으므로 자르지 않는다.
    public init?(_ raw: String) {
        guard !raw.isEmpty, !raw.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else { return nil }
        secret = raw
    }

    public func reveal() -> String { secret }

    public var description: String { "MailPassword(•••)" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: []) }
}
