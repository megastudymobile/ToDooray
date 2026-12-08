// Author: JunyoungJung · 2026-12-08
import Briefing
import Foundation
import Testing
@testable import ToDoorayApp

/// 버리는 UserDefaults 묶음과 같은 이름의 테스트 키체인 서비스를 쓰는 저장소. 끝나면 둘 다 지운다.
@MainActor
private final class ThrowawayStore {
    let suite = "ToDoorayTests.jev.\(UUID().uuidString)"
    let defaults: UserDefaults
    let store: SettingsStore

    init() {
        defaults = UserDefaults(suiteName: suite)!
        store = SettingsStore(defaults: defaults, keychainService: suite)
    }

    func cleanUp() {
        defaults.removePersistentDomain(forName: suite)
        try? TypeSafeKeyStore(service: suite).delete()
    }

    /// UserDefaults에 저장된 모든 값을 이어 붙인 글. 키가 들어가지 않았는지 본다.
    var everythingInDefaults: String {
        defaults.persistentDomain(forName: suite).map { String(describing: $0) } ?? ""
    }
}

@MainActor
@Suite struct JevConnectionTests {
    @Test func savingAKeyStoresItOnlyInTheKeychainAndTurnsJudgingOn() throws {
        let throwaway = ThrowawayStore()
        defer { throwaway.cleanUp() }
        let model = AppModel(store: throwaway.store, feed: nil)
        let jev = JevConnection(store: throwaway.store, model: model)
        #expect(!jev.hasKey)
        #expect(!model.briefing.settings.realtime.jevEnabled)

        try jev.save("  ts-live-key-456  ")

        #expect(jev.hasKey)
        #expect(model.briefing.settings.realtime.jevEnabled)
        #expect(throwaway.store.loadJevKey()?.reveal() == "ts-live-key-456")
        #expect(TypeSafeKeyStore(service: throwaway.suite).read()?.reveal() == "ts-live-key-456")
        #expect(!throwaway.everythingInDefaults.contains("ts-live-key-456"))
        // 토글은 브리핑 설정과 함께 저장되어 다시 켜도 남는다.
        #expect(throwaway.store.loadBriefing().settings.realtime.jevEnabled)
    }

    @Test func theToggleTurnsOffWithoutDeletingTheKey() throws {
        let throwaway = ThrowawayStore()
        defer { throwaway.cleanUp() }
        let model = AppModel(store: throwaway.store, feed: nil)
        let jev = JevConnection(store: throwaway.store, model: model)
        try jev.save("ts-live-key-456")

        jev.setEnabled(false)

        #expect(!model.briefing.settings.realtime.jevEnabled)
        #expect(jev.hasKey)
        #expect(throwaway.store.loadJevKey() != nil)
        jev.setEnabled(true)
        #expect(model.briefing.settings.realtime.jevEnabled)
    }

    @Test func deletingTheKeyRemovesItAndTurnsJudgingOff() throws {
        let throwaway = ThrowawayStore()
        defer { throwaway.cleanUp() }
        let model = AppModel(store: throwaway.store, feed: nil)
        let jev = JevConnection(store: throwaway.store, model: model)
        try jev.save("ts-live-key-456")

        try jev.delete()

        #expect(!jev.hasKey)
        #expect(!model.briefing.settings.realtime.jevEnabled)
        #expect(throwaway.store.loadJevKey() == nil)
        // 다시 만들어도 키가 없다.
        #expect(!JevConnection(store: throwaway.store, model: model).hasKey)
    }

    @Test func anEmptyOrMalformedKeyIsRefusedAndNothingChanges() {
        let throwaway = ThrowawayStore()
        defer { throwaway.cleanUp() }
        let model = AppModel(store: throwaway.store, feed: nil)
        let jev = JevConnection(store: throwaway.store, model: model)

        #expect(throws: JevConnection.SaveError.malformed) { try jev.save("   ") }
        #expect(throws: JevConnection.SaveError.malformed) { try jev.save("ts-key\nX-Other: 1") }

        #expect(!jev.hasKey)
        #expect(!model.briefing.settings.realtime.jevEnabled)
        #expect(throwaway.store.loadJevKey() == nil)
    }
}
