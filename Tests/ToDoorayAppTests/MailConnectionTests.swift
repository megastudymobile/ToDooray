// Author: JunyoungJung · 2026-12-02
import Briefing
import DooraySync
import Foundation
import Testing
@testable import ToDoorayApp

/// 버리는 UserDefaults 묶음과 같은 이름의 테스트 키체인 서비스를 쓰는 저장소. 끝나면 둘 다 지운다.
@MainActor
private final class ThrowawayStore {
    let suite = "ToDoorayTests.mail.\(UUID().uuidString)"
    let defaults: UserDefaults
    let store: SettingsStore

    init() {
        defaults = UserDefaults(suiteName: suite)!
        store = SettingsStore(defaults: defaults, keychainService: suite)
    }

    func cleanUp() {
        defaults.removePersistentDomain(forName: suite)
        try? MailPasswordStore(service: suite).delete()
    }
}

/// 묻는 계정을 기록하고 정해 둔 결과를 돌려주는 확인.
private actor ProbeLog {
    private(set) var accounts: [MailAccount] = []
    var result: Result<Void, MailError> = .success(())

    func set(_ result: Result<Void, MailError>) {
        self.result = result
    }

    func ask(_ account: MailAccount) -> Result<Void, MailError> {
        accounts.append(account)
        return result
    }
}

private func draft(address: String = "me@example.com", password: String = "", host: String = "imap.dooray.com", port: String = "993") -> MailDraft {
    var draft = MailDraft()
    draft.address = address
    draft.password = password
    draft.host = host
    draft.port = port
    return draft
}

@MainActor
@Suite struct MailConnectionTests {
    private let now = try! Date.ISO8601FormatStyle().parse("2026-12-02T14:02:00+09:00")

    @Test func savesAddressInDefaultsAndPasswordOnlyInTheKeychain() async throws {
        let throwaway = ThrowawayStore()
        defer { throwaway.cleanUp() }
        let probes = ProbeLog()
        let mail = MailConnection(store: throwaway.store, probe: { await probes.ask($0) }, clock: { now })
        #expect(!mail.hasAccount)
        #expect(mail.source() == nil)

        try mail.save(draft(password: "fixture-imap-secret"))
        await mail.waitForCheck()

        #expect(mail.hasAccount)
        #expect(mail.isActive)
        #expect(mail.status == .connected(at: now))
        // 저장 뒤 확인은 저장한 계정으로 한다.
        let asked = await probes.accounts
        #expect(asked.first?.address == "me@example.com")
        #expect(asked.first?.password.reveal() == "fixture-imap-secret")

        // UserDefaults에는 비밀번호가 없다.
        let stored = throwaway.defaults.persistentDomain(forName: throwaway.suite) ?? [:]
        let flattened = stored.values.map { value in
            (value as? Data).map { String(decoding: $0, as: UTF8.self) } ?? "\(value)"
        }.joined()
        #expect(flattened.contains("me@example.com"))
        #expect(!flattened.contains("fixture-imap-secret"))
        #expect(MailPasswordStore(service: throwaway.suite).read()?.reveal() == "fixture-imap-secret")

        // 앱을 다시 켜도 계정이 있다. 상태는 다시 확인할 때까지 비어 있다.
        let reopened = MailConnection(store: SettingsStore(defaults: throwaway.defaults, keychainService: throwaway.suite))
        #expect(reopened.hasAccount)
        #expect(reopened.settings == MailAccountSettings(enabled: true, address: "me@example.com"))
        #expect(reopened.status == nil)
    }

    @Test func anEmptyPasswordFieldKeepsTheSavedPassword() async throws {
        let throwaway = ThrowawayStore()
        defer { throwaway.cleanUp() }
        let probes = ProbeLog()
        let mail = MailConnection(store: throwaway.store, probe: { await probes.ask($0) }, clock: { now })

        #expect(throws: MailConnection.SaveError.invalid(.passwordMissing)) { try mail.save(draft()) }
        try mail.save(draft(password: "first"))
        await mail.waitForCheck()
        try mail.save(draft(address: "other@example.com", host: "imap.example.com", port: "1993"))
        await mail.waitForCheck()

        let last = try #require(await probes.accounts.last)
        #expect(last.address == "other@example.com")
        #expect(last.host == "imap.example.com")
        #expect(last.port == 1993)
        #expect(last.password.reveal() == "first")
    }

    @Test func checkFailuresBecomeStatuses() async throws {
        let throwaway = ThrowawayStore()
        defer { throwaway.cleanUp() }
        let probes = ProbeLog()
        let mail = MailConnection(store: throwaway.store, probe: { await probes.ask($0) }, clock: { now })

        await probes.set(.failure(.authFailed))
        try mail.check(draft(password: "typed"))
        await mail.waitForCheck()
        #expect(mail.status == .authFailed(at: now))
        // 확인은 저장하지 않는다.
        #expect(!mail.hasAccount)

        await probes.set(.failure(.timedOut))
        try mail.check(draft(password: "typed"))
        await mail.waitForCheck()
        #expect(mail.status == .unreachable(at: now))

        mail.record(.failure(.cancelled))
        #expect(mail.status == .unreachable(at: now))
        mail.record(.failure(.malformed("x")))
        #expect(mail.status == .failed(at: now))
    }

    @Test func draftProblems() {
        #expect(throws: MailConnection.SaveError.invalid(.address)) { try MailConnection(store: ThrowawayStore().store).check(draft(address: "me")) }
        #expect(draft(port: "abc").account(saved: nil) == .failure(.port))
        #expect(draft(host: "bad host").account(saved: nil) == .failure(.host))
        #expect(draft(password: "a\nb").account(saved: nil) == .failure(.passwordMalformed))
        #expect(draft(password: "").account(saved: MailPassword("kept")).map { $0.password.reveal() } == .success("kept"))
    }

    @Test func turningMailOffRemovesTheSource() throws {
        let throwaway = ThrowawayStore()
        defer { throwaway.cleanUp() }
        let mail = MailConnection(store: throwaway.store, probe: { _ in .success(()) }, clock: { now })
        try mail.save(draft(password: "fixture"))
        #expect(mail.source() != nil)

        mail.setEnabled(false)
        #expect(mail.hasAccount)
        #expect(!mail.isActive)
        #expect(mail.source() == nil)
        #expect(SettingsStore(defaults: throwaway.defaults, keychainService: throwaway.suite).loadMailAccount().enabled == false)
    }

    @Test func badgesAndDetails() {
        let seoul = TimeZone(identifier: "Asia/Seoul")!
        #expect(ConnectionText.mail(hasAccount: false, enabled: true, status: nil, checking: false) == .init(label: "설정 필요", settled: false))
        #expect(ConnectionText.mail(hasAccount: true, enabled: false, status: nil, checking: false) == .init(label: "사용 안 함", settled: true))
        #expect(ConnectionText.mail(hasAccount: true, enabled: true, status: nil, checking: false) == .init(label: "확인 전", settled: false))
        #expect(ConnectionText.mail(hasAccount: true, enabled: true, status: nil, checking: true) == .init(label: "확인 중", settled: true))
        #expect(ConnectionText.mail(hasAccount: true, enabled: true, status: .connected(at: now), checking: false) == .init(label: "연결됨", settled: true))
        #expect(ConnectionText.mail(hasAccount: true, enabled: true, status: .authFailed(at: now), checking: false) == .init(label: "인증 실패", settled: false))
        #expect(ConnectionText.mail(hasAccount: true, enabled: true, status: .unreachable(at: now), checking: false) == .init(label: "연결 안 됨", settled: false))

        #expect(ConnectionText.mailDetail(nil, checking: false) == "아직 확인하지 않았습니다")
        #expect(ConnectionText.mailDetail(.connected(at: now), checking: false, timeZone: seoul) == "연결됨 · 받은편지함 읽기 가능 · 14:02 확인")
        #expect(ConnectionText.mailDetail(.authFailed(at: now), checking: false, timeZone: seoul) == "인증 실패 · IMAP 사용 설정과 비밀번호를 확인해 주세요 · 14:02 확인")
        #expect(ConnectionText.mailDetail(.unreachable(at: now), checking: false, timeZone: seoul) == "서버에 연결하지 못함 · 네트워크와 서버 주소를 확인해 주세요 · 14:02 확인")
    }

    @Test func onboardingKeepsImportedMailOnlyWithAnAccount() {
        var legacy = BriefingSettings()
        legacy.realtime.sources = [.chat, .mail]
        let current = BriefingPreferences.off
        #expect(OnboardingFlow(current: current, legacy: .imported(legacy)).draft.realtime.sources == [.chat])
        #expect(OnboardingFlow(current: current, legacy: .imported(legacy), mailReady: true).draft.realtime.sources == [.chat, .mail])
    }
}
