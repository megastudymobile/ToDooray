// Author: JunyoungJung · 2026-12-08
import Briefing
import Foundation
import Observation
import os
import Security

/// TypeSafe API 키의 키체인 항목. 메일 비밀번호(`MailPasswordStore`)와 같은 방식이다. API 토큰과 같은
/// 서비스(앱 번들 ID) 아래의 별도 일반 암호 항목이고, 이 Mac에서만 쓰며 잠금이 풀린 동안만 읽힌다.
///
/// 키는 이 항목에만 있다. UserDefaults, 로그, 디버그 출력, AI 입력에는 들어가지 않는다.
struct TypeSafeKeyStore: Sendable {
    static let account = "typesafe-api-key"

    let service: String
    private static let log = Logger(subsystem: "ToDooray", category: "jev")

    /// 키체인이 돌려준 실패 상태.
    struct Failure: Error, Equatable {
        let status: OSStatus
    }

    /// 없거나 읽지 못하면 nil. 실패 상태만 로그에 남긴다.
    func read() -> JevAPIKey? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data, let text = String(data: data, encoding: .utf8) else {
            if status != errSecSuccess, status != errSecItemNotFound {
                Self.log.error("TypeSafe key read failed with status \(status)")
            }
            return nil
        }
        return JevAPIKey(text)
    }

    /// 있으면 값을 바꾸고, 없으면 만든다.
    func save(_ key: JevAPIKey) throws(Failure) {
        let data = Data(key.reveal().utf8)
        var status = SecItemUpdate(baseQuery as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = baseQuery
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            item[kSecAttrLabel as String] = "ToDooray TypeSafe API 키"
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    /// 없어도 성공이다.
    func delete() throws(Failure) {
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

/// 브리핑 탭의 Jev 판정 구획. API 키는 `SettingsStore`를 거쳐 키체인에 두고, 토글은 브리핑 설정의
/// `realtime.jevEnabled`다. 키를 저장하면 토글이 켜지고, 키를 지우면 꺼진다. 토글만 끌 수도 있다.
@MainActor
@Observable
final class JevConnection {
    /// 키체인에 키가 있는지. 키 자체는 들고 있지 않는다.
    private(set) var hasKey: Bool

    @ObservationIgnored private let store: SettingsStore
    @ObservationIgnored private let model: AppModel

    init(store: SettingsStore, model: AppModel) {
        self.store = store
        self.model = model
        hasKey = store.loadJevKey() != nil
    }

    var isEnabled: Bool { model.briefing.settings.realtime.jevEnabled }

    enum SaveError: Error, Equatable {
        /// 비었거나 헤더에 넣을 수 없는 문자가 있다.
        case malformed
        case keychain(OSStatus)
    }

    /// 입력한 키를 키체인에 저장하고 Jev 판정을 켠다.
    func save(_ raw: String) throws(SaveError) {
        guard let key = JevAPIKey(raw) else { throw .malformed }
        do {
            try store.saveJevKey(key)
        } catch {
            throw .keychain(error.status)
        }
        hasKey = true
        setEnabled(true)
    }

    /// 키체인의 키를 지우고 Jev 판정을 끈다.
    func delete() throws(SaveError) {
        do {
            try store.deleteJevKey()
        } catch {
            throw .keychain(error.status)
        }
        hasKey = false
        setEnabled(false)
    }

    /// 토글. 키는 그대로 둔다.
    func setEnabled(_ on: Bool) {
        var briefing = model.briefing
        guard briefing.settings.realtime.jevEnabled != on else { return }
        briefing.settings.realtime.jevEnabled = on
        model.setBriefing(briefing)
    }
}
