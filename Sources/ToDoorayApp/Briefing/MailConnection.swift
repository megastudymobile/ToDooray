// Author: JunyoungJung · 2026-12-02
import Briefing
import DooraySync
import Foundation
import Observation

/// 연결 탭 메일 구획의 저장 값. 비밀번호는 여기 없고 키체인에만 있다.
struct MailAccountSettings: Codable, Equatable, Sendable {
    /// "메일을 브리핑에 포함".
    var enabled = true
    var address = ""
    var host = MailAccount.standardHost
    var port = MailAccount.standardPort

    init(enabled: Bool = true, address: String = "", host: String = MailAccount.standardHost, port: Int = MailAccount.standardPort) {
        self.enabled = enabled
        self.address = address
        self.host = host
        self.port = port
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, address, host, port
    }

    /// 빠진 키는 기본값을 쓴다.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        address = try container.decodeIfPresent(String.self, forKey: .address) ?? ""
        host = try container.decodeIfPresent(String.self, forKey: .host) ?? MailAccount.standardHost
        port = try container.decodeIfPresent(Int.self, forKey: .port) ?? MailAccount.standardPort
    }
}

/// 메일 구획에 입력 중인 값. 비밀번호 칸이 비어 있으면 저장된 비밀번호를 그대로 쓴다.
struct MailDraft: Equatable {
    var address = ""
    var password = ""
    var host = MailAccount.standardHost
    var port = String(MailAccount.standardPort)

    init() {}

    init(_ settings: MailAccountSettings) {
        address = settings.address
        host = settings.host
        port = String(settings.port)
    }

    /// 저장하거나 확인할 때 고칠 곳.
    enum Problem: Error, Equatable {
        case address
        case passwordMissing
        case passwordMalformed
        case host
        case port
    }

    /// 입력 값으로 계정을 만든다. 비밀번호 칸이 비어 있으면 `saved`를 쓴다.
    func account(saved: MailPassword?) -> Result<MailAccount, Problem> {
        let address = address.trimmingCharacters(in: .whitespaces)
        let host = host.trimmingCharacters(in: .whitespaces)
        guard let port = Int(port.trimmingCharacters(in: .whitespaces)) else { return .failure(.port) }
        switch MailAccount.check(address: address, host: host, port: port) {
        case .address: return .failure(.address)
        case .host: return .failure(.host)
        case .port: return .failure(.port)
        case nil: break
        }
        let secret: MailPassword
        if password.isEmpty {
            guard let saved else { return .failure(.passwordMissing) }
            secret = saved
        } else {
            guard let typed = MailPassword(password) else { return .failure(.passwordMalformed) }
            secret = typed
        }
        guard let account = MailAccount(address: address, password: secret, host: host, port: port) else { return .failure(.address) }
        return .success(account)
    }
}

/// 마지막으로 안 메일 연결 상태. "연결 확인"과 감시의 메일 확인이 함께 바꾼다.
enum MailStatus: Equatable, Sendable {
    case connected(at: Date)
    case authFailed(at: Date)
    case unreachable(at: Date)
    case failed(at: Date)

    /// 메일 오류를 상태로. 취소는 상태를 바꾸지 않는다.
    init?(_ error: MailError, at date: Date) {
        switch error {
        case .authFailed: self = .authFailed(at: date)
        case .unreachable, .timedOut: self = .unreachable(at: date)
        case .refused, .malformed, .staleUIDValidity: self = .failed(at: date)
        case .cancelled: return nil
        }
    }

    var checkedAt: Date {
        switch self {
        case .connected(let date), .authFailed(let date), .unreachable(let date), .failed(let date): date
        }
    }
}

/// 연결 탭의 메일 구획과 브리핑이 함께 보는 메일 계정. 값은 `SettingsStore`에 저장하고, 상태는
/// 메모리에만 둔다. 앱을 다시 켜면 다시 확인할 때까지 "확인 전"이다.
@MainActor
@Observable
final class MailConnection {
    private(set) var settings: MailAccountSettings
    /// 키체인에 비밀번호가 있는지. 비밀번호 자체는 들고 있지 않는다.
    private(set) var hasPassword: Bool
    private(set) var status: MailStatus?
    private(set) var checking = false

    typealias Probe = @Sendable (MailAccount) async -> Result<Void, MailError>

    @ObservationIgnored private let store: SettingsStore
    @ObservationIgnored private let probe: Probe
    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored private var checkTask: Task<Void, Never>?

    init(store: SettingsStore, probe: @escaping Probe = MailConnection.askServer, clock: @escaping () -> Date = Date.init) {
        self.store = store
        self.probe = probe
        self.clock = clock
        settings = store.loadMailAccount()
        hasPassword = store.loadMailPassword() != nil
    }

    /// 주소와 비밀번호가 저장돼 있다. 실시간 감시의 "메일"과 처음 켜기의 메일 줄을 켤 수 있다.
    var hasAccount: Bool {
        hasPassword && MailAccount.check(address: settings.address, host: settings.host, port: settings.port) == nil
    }

    /// 브리핑이 메일을 읽는다: 계정이 있고 "메일을 브리핑에 포함"이 켜져 있다.
    var isActive: Bool { hasAccount && settings.enabled }

    /// "메일을 브리핑에 포함". 바로 저장한다.
    func setEnabled(_ on: Bool) {
        settings.enabled = on
        store.saveMailAccount(settings)
    }

    enum SaveError: Error, Equatable {
        case invalid(MailDraft.Problem)
        case keychain(OSStatus)
    }

    /// 입력 값을 저장한다. 비밀번호 칸이 비어 있으면 저장된 비밀번호를 그대로 둔다. 저장한 뒤 바로
    /// 연결을 확인한다.
    func save(_ draft: MailDraft) throws(SaveError) {
        let saved = store.loadMailPassword()
        let account: MailAccount
        switch draft.account(saved: saved) {
        case .success(let valid): account = valid
        case .failure(let problem): throw .invalid(problem)
        }
        if account.password != saved {
            do {
                try store.saveMailPassword(account.password)
            } catch {
                throw .keychain(error.status)
            }
        }
        settings = MailAccountSettings(enabled: settings.enabled, address: account.address, host: account.host, port: account.port)
        store.saveMailAccount(settings)
        hasPassword = true
        status = nil
        check(account)
    }

    /// "연결 확인". 입력 중인 값으로 확인하고, 비밀번호 칸이 비어 있으면 저장된 비밀번호를 쓴다.
    func check(_ draft: MailDraft) throws(SaveError) {
        switch draft.account(saved: store.loadMailPassword()) {
        case .success(let account): check(account)
        case .failure(let problem): throw .invalid(problem)
        }
    }

    /// 확인 중이면 그 결과를 기다린다.
    @discardableResult
    func check(_ account: MailAccount) -> Task<Void, Never> {
        if let checkTask { return checkTask }
        checking = true
        let probe = probe
        let task = Task { [weak self] in
            let result = await probe(account)
            guard let self else { return }
            self.record(result)
            self.checking = false
            self.checkTask = nil
        }
        checkTask = task
        return task
    }

    /// 확인 중인 것이 끝날 때까지 기다린다. 콘솔과 테스트가 쓴다.
    func waitForCheck() async {
        await checkTask?.value
    }

    /// 브리핑이 읽을 메일. 계정이 없거나 꺼져 있으면 nil. 읽을 때마다 결과를 상태에 남긴다.
    func source() -> (any MailSource)? {
        guard isActive, let password = store.loadMailPassword(),
              let account = MailAccount(address: settings.address, password: password, host: settings.host, port: settings.port)
        else { return nil }
        return RecordingMailSource(client: MailClient(account: account)) { [weak self] result in
            self?.record(result)
        }
    }

    /// 확인이나 브리핑의 메일 읽기 결과를 상태로.
    func record(_ result: Result<Void, MailError>) {
        switch result {
        case .success: status = .connected(at: clock())
        case .failure(let error): status = MailStatus(error, at: clock()) ?? status
        }
    }

    #if DEBUG
    /// 디버그 콘솔이 상태를 바로 넣는다. 화면 캡처용이다.
    func force(_ status: MailStatus?) {
        self.status = status
    }
    #endif

    /// 실제 서버에 묻는다: 로그인해서 받은편지함을 읽기 전용으로 열고 닫는다.
    nonisolated static func askServer(_ account: MailAccount) async -> Result<Void, MailError> {
        do throws(MailError) {
            _ = try await MailClient(account: account).check()
            return .success(())
        } catch {
            return .failure(error)
        }
    }
}

/// 감시기에 넘기는 메일 읽기. 읽은 결과를 연결 탭의 상태에도 남긴다. 그래서 브리핑 중에 비밀번호가
/// 바뀌어 인증에 실패하면 연결 탭이 "인증 실패"를 보인다.
private final class RecordingMailSource: MailSource {
    private let client: MailClient
    private let record: @MainActor @Sendable (Result<Void, MailError>) -> Void

    init(client: MailClient, record: @escaping @MainActor @Sendable (Result<Void, MailError>) -> Void) {
        self.client = client
        self.record = record
    }

    func scanMail(since: Date, now: Date) async throws(MailError) -> MailScan {
        do throws(MailError) {
            let scan = try await client.scanMail(since: since, now: now)
            await record(.success(()))
            return scan
        } catch {
            await record(.failure(error))
            throw error
        }
    }
}
