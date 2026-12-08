import Briefing
import DooraySync
import Foundation
import os
import Security

struct KeychainError: Error, Equatable {
    let status: OSStatus
}

/// The only reader and writer of persisted settings. The token lives in the Keychain, and
/// the two addresses and the task filter in UserDefaults. The token never enters
/// UserDefaults or a log line. 브리핑 설정도 업무 필터처럼 UserDefaults에 JSON으로 둔다.
/// 메일 계정은 주소·서버·포트·포함 여부를 UserDefaults에, IMAP 비밀번호를 토큰 옆의 별도 키체인
/// 항목(`MailPasswordStore`)에 둔다. TypeSafe API 키도 별도 키체인 항목(`TypeSafeKeyStore`)에만 둔다.
@MainActor
final class SettingsStore {
    private enum Backend {
        case system(defaults: UserDefaults, keychainService: String)
        /// Nothing is read from or written to the Keychain or UserDefaults.
        case memory(MemoryValues)
    }

    /// 메모리 백엔드가 들고 있는 값.
    private struct MemoryValues {
        var settings: Settings
        var filter: TaskFilter
        var display = TaskDisplay()
        var briefing: BriefingPreferences
        var mail: MailAccountSettings
        var mailPassword: MailPassword?
        var jevKey: JevAPIKey?
    }

    private static let account = "dooray-api-token"
    private static let filterKey = "taskFilter"
    private static let displayKey = "taskDisplay"
    private static let briefingKey = "briefing"
    private static let mailKey = "mailAccount"
    private static let log = Logger(subsystem: "ToDooray", category: "settings")
    private var backend: Backend

    init(environment: [String: String] = ProcessInfo.processInfo.environment, bundle: Bundle = .main) {
        #if DEBUG
        // End-to-end runs pass a fake token here so they can never read or replace a real one.
        if let path = environment["TODOORAY_CONFIG"] {
            backend = .memory(Self.config(at: path))
            return
        }
        #endif
        backend = .system(defaults: .standard, keychainService: bundle.bundleIdentifier ?? "ToDooray")
    }

    /// 테스트가 버리는 UserDefaults 묶음을 넘겨 시스템 백엔드를 확인할 때 쓴다.
    init(defaults: UserDefaults, keychainService: String) {
        backend = .system(defaults: defaults, keychainService: keychainService)
    }

    func load() -> Settings {
        switch backend {
        case .memory(let values):
            return values.settings
        case .system(let defaults, let service):
            return Settings(
                apiBase: defaults.string(forKey: "apiBase").flatMap(Settings.parseAPIBase) ?? Settings.defaultAPIBase,
                webBase: defaults.string(forKey: "webBase").flatMap(Settings.parseWebBase),
                token: Self.readToken(service: service)
            )
        }
    }

    func save(_ settings: Settings) throws(KeychainError) {
        switch backend {
        case .memory(var values):
            values.settings = settings
            backend = .memory(values)
        case .system(let defaults, let service):
            if let token = settings.token {
                try Self.writeToken(token, service: service)
            }
            defaults.set(settings.apiBase.absoluteString, forKey: "apiBase")
            defaults.set(settings.webBase?.absoluteString, forKey: "webBase")
        }
    }

    func loadFilter() -> TaskFilter {
        switch backend {
        case .memory(let values):
            return values.filter
        case .system(let defaults, _):
            guard let data = defaults.data(forKey: Self.filterKey) else { return .showAll }
            do {
                return try JSONDecoder().decode(TaskFilter.self, from: data)
            } catch {
                Self.log.error("Ignoring an unreadable task filter: \(error)")
                return .showAll
            }
        }
    }

    func saveFilter(_ filter: TaskFilter) {
        switch backend {
        case .memory(var values):
            values.filter = filter
            backend = .memory(values)
        case .system(let defaults, _):
            defaults.set(try? JSONEncoder().encode(filter), forKey: Self.filterKey)
        }
    }

    /// 직접 숨긴 업무와 오래 밀린 업무의 기준. 저장한 적이 없거나 읽을 수 없으면 기본값(14일, 숨김 없음)이다.
    func loadDisplay() -> TaskDisplay {
        switch backend {
        case .memory(let values):
            return values.display
        case .system(let defaults, _):
            guard let data = defaults.data(forKey: Self.displayKey) else { return TaskDisplay() }
            do {
                return try JSONDecoder().decode(TaskDisplay.self, from: data)
            } catch {
                Self.log.error("Ignoring unreadable task display options: \(error)")
                return TaskDisplay()
            }
        }
    }

    func saveDisplay(_ display: TaskDisplay) {
        switch backend {
        case .memory(var values):
            values.display = display
            backend = .memory(values)
        case .system(let defaults, _):
            defaults.set(try? JSONEncoder().encode(display), forKey: Self.displayKey)
        }
    }

    /// 저장한 적이 없거나 읽을 수 없으면 꺼진 기본값.
    func loadBriefing() -> BriefingPreferences {
        switch backend {
        case .memory(let values):
            return values.briefing
        case .system(let defaults, _):
            guard let data = defaults.data(forKey: Self.briefingKey) else { return .off }
            do {
                return try JSONDecoder().decode(BriefingPreferences.self, from: data)
            } catch {
                Self.log.error("Ignoring unreadable briefing settings: \(error)")
                return .off
            }
        }
    }

    func saveBriefing(_ briefing: BriefingPreferences) {
        switch backend {
        case .memory(var values):
            values.briefing = briefing
            backend = .memory(values)
        case .system(let defaults, _):
            defaults.set(try? JSONEncoder().encode(briefing), forKey: Self.briefingKey)
        }
    }

    /// 저장한 적이 없거나 읽을 수 없으면 비어 있는 기본값(서버와 포트는 Dooray 값).
    func loadMailAccount() -> MailAccountSettings {
        switch backend {
        case .memory(let values):
            return values.mail
        case .system(let defaults, _):
            guard let data = defaults.data(forKey: Self.mailKey) else { return MailAccountSettings() }
            do {
                return try JSONDecoder().decode(MailAccountSettings.self, from: data)
            } catch {
                Self.log.error("Ignoring unreadable mail settings: \(error)")
                return MailAccountSettings()
            }
        }
    }

    func saveMailAccount(_ account: MailAccountSettings) {
        switch backend {
        case .memory(var values):
            values.mail = account
            backend = .memory(values)
        case .system(let defaults, _):
            defaults.set(try? JSONEncoder().encode(account), forKey: Self.mailKey)
        }
    }

    func loadMailPassword() -> MailPassword? {
        switch backend {
        case .memory(let values): values.mailPassword
        case .system(_, let service): MailPasswordStore(service: service).read()
        }
    }

    func saveMailPassword(_ password: MailPassword) throws(KeychainError) {
        switch backend {
        case .memory(var values):
            values.mailPassword = password
            backend = .memory(values)
        case .system(_, let service):
            do {
                try MailPasswordStore(service: service).save(password)
            } catch {
                throw KeychainError(status: error.status)
            }
        }
    }

    func loadJevKey() -> JevAPIKey? {
        switch backend {
        case .memory(let values): values.jevKey
        case .system(_, let service): TypeSafeKeyStore(service: service).read()
        }
    }

    func saveJevKey(_ key: JevAPIKey) throws(KeychainError) {
        switch backend {
        case .memory(var values):
            values.jevKey = key
            backend = .memory(values)
        case .system(_, let service):
            do {
                try TypeSafeKeyStore(service: service).save(key)
            } catch {
                throw KeychainError(status: error.status)
            }
        }
    }

    func deleteJevKey() throws(KeychainError) {
        switch backend {
        case .memory(var values):
            values.jevKey = nil
            backend = .memory(values)
        case .system(_, let service):
            do {
                try TypeSafeKeyStore(service: service).delete()
            } catch {
                throw KeychainError(status: error.status)
            }
        }
    }

    private static func itemQuery(service: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    private static func readToken(service: String) -> APIToken? {
        var query = itemQuery(service: service)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data, let text = String(data: data, encoding: .utf8) else {
            if status != errSecSuccess, status != errSecItemNotFound {
                log.error("Keychain read failed with status \(status)")
            }
            return nil
        }
        return APIToken(text)
    }

    private static func writeToken(_ token: APIToken, service: String) throws(KeychainError) {
        let data = Data(token.reveal().utf8)
        let query = itemQuery(service: service)
        var status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    #if DEBUG
    private struct ConfigFile: Decodable {
        let apiBase: String?
        let webBase: String?
        let token: String?
        let filter: TaskFilter?
        /// 직접 숨긴 업무와 오래 밀린 업무의 기준. 콘솔 `display`와 같은 JSON이다.
        let display: TaskDisplay?
        /// 브리핑 탭의 값. 콘솔 `briefing settings`와 같은 JSON이다.
        let briefing: BriefingPreferences?
        /// 연결 탭의 메일 계정. 비밀번호는 `mailPassword`에 따로 둔다. 둘 다 지어낸 값만 쓴다.
        let mail: MailAccountSettings?
        let mailPassword: String?
        /// TypeSafe API 키. 지어낸 값만 쓴다.
        let jevKey: String?
    }

    private static func config(at path: String) -> MemoryValues {
        guard let data = FileManager.default.contents(atPath: path),
              let file = try? JSONDecoder().decode(ConfigFile.self, from: data) else {
            return MemoryValues(settings: .empty, filter: .showAll, briefing: .off, mail: MailAccountSettings(), mailPassword: nil)
        }
        let settings = Settings(
            apiBase: file.apiBase.flatMap(Settings.parseAPIBase) ?? Settings.defaultAPIBase,
            webBase: file.webBase.flatMap(Settings.parseWebBase),
            token: file.token.flatMap { APIToken($0) }
        )
        return MemoryValues(
            settings: settings, filter: file.filter ?? .showAll, display: file.display ?? TaskDisplay(), briefing: file.briefing ?? .off,
            mail: file.mail ?? MailAccountSettings(), mailPassword: file.mailPassword.flatMap(MailPassword.init),
            jevKey: file.jevKey.flatMap(JevAPIKey.init)
        )
    }
    #endif
}
