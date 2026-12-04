// Author: JunyoungJung · 2026-12-02
import Foundation
import os
import Security

/// IMAP 비밀번호의 키체인 항목. API 토큰과 같은 서비스(앱 번들 ID) 아래의 별도 일반 암호 항목이고,
/// 계정 이름은 `account`다. 이 Mac에서만 쓰고(동기화·이전 안 함) 잠금이 풀린 동안만 읽힌다. 항목을
/// 만든 앱만 묻지 않고 읽는다.
///
/// 비밀번호는 이 항목에만 있다. UserDefaults, 로그, 디버그 출력, AI 입력에는 들어가지 않는다.
public struct MailPasswordStore: Sendable {
    public static let account = "dooray-mail-imap-password"

    public let service: String
    private static let log = Logger(subsystem: "ToDooray", category: "mail")

    public init(service: String) {
        self.service = service
    }

    /// 키체인이 돌려준 실패 상태.
    public struct Failure: Error, Equatable, Sendable {
        public let status: OSStatus
    }

    /// 없거나 읽지 못하면 nil. 실패 상태만 로그에 남긴다.
    public func read() -> MailPassword? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data, let text = String(data: data, encoding: .utf8) else {
            if status != errSecSuccess, status != errSecItemNotFound {
                Self.log.error("Mail password read failed with status \(status)")
            }
            return nil
        }
        return MailPassword(text)
    }

    /// 있으면 값을 바꾸고, 없으면 만든다.
    public func save(_ password: MailPassword) throws(Failure) {
        let data = Data(password.reveal().utf8)
        var status = SecItemUpdate(baseQuery as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = baseQuery
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            item[kSecAttrLabel as String] = "ToDooray Dooray 메일 IMAP 비밀번호"
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    /// 없어도 성공이다.
    public func delete() throws(Failure) {
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status: status) }
    }

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: Self.account,
        ]
    }
}
