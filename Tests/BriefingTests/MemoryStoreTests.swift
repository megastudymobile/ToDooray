// Author: JunyoungJung · 2026-12-02
import Foundation
import Testing
@testable import Briefing

/// 테스트 하나가 쓰는 폴더. `TODOORAY_TEST_SCRATCH`가 있으면 그 아래에 만들고 끝나면 지운다.
private func withFolder(_ body: (URL) async throws -> Void) async throws {
    let base = ProcessInfo.processInfo.environment["TODOORAY_TEST_SCRATCH"].map { URL(filePath: $0) } ?? URL.temporaryDirectory
    let root = base.appending(path: "MemoryStoreTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try await body(root)
}

private let now = at("2026-12-02T15:31:00+09:00")
private let legacyFixture = fixturesRoot.appending(path: "memory/legacy.json")

private func store(_ root: URL, legacy: URL? = nil) -> MemoryStore {
    MemoryStore(directory: root.appending(path: "briefings"), legacy: legacy, timeZone: seoul)
}

@Suite struct MemoryStoreTests {
    @Test func writesPrivatelyAndReadsBack() async throws {
        try await withFolder { root in
            let store = store(root)
            #expect(try await store.load() == Memory())
            try await store.update { memory throws(MemoryError) in
                try memory.setEntry(.person, name: "김예시", [.team: "QA팀"], today: LocalDay("2026-12-02")!)
            }
            let file = root.appending(path: "briefings/memory.json")
            let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
            #expect(attributes[.posixPermissions] as? Int == 0o600)
            #expect(try file.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
            #expect(try await store.load().people["김예시"]?[.team] == "QA팀")
            // 실패한 동작은 파일을 바꾸지 않는다.
            let before = try Data(contentsOf: file)
            await #expect(throws: MemoryError.self) {
                try await store.update { memory throws(MemoryError) in
                    try memory.setEntry(.person, name: "박예시", [.team: "QA팀"], today: LocalDay("2026-12-02")!)
                    try memory.removeRule(number: 3)
                }
            }
            #expect(try Data(contentsOf: file) == before)
        }
    }

    @Test func learnWritesBriefingEntries() async throws {
        try await withFolder { root in
            let store = store(root)
            let proposal = MemoryProposal(
                facts: [.init(kind: .person, name: "천예시", fields: [.team: "QA팀"], source: "task")],
                asks: [.init(kind: .person, name: "천예시", missing: [.role])]
            )
            let result = try await store.learn(proposal, myName: "홍길동", now: now)
            #expect(result.learned == [.person: 1])
            #expect(result.asked == ["사람 천예시 — 직책·역할 모름"])
            let memory = try await store.load()
            #expect(memory.people["천예시"] == MemoryEntry(fields: [.team: "QA팀"], author: .briefing(source: .task), at: LocalDay("2026-12-02")!))
            #expect(memory.asks.first?.at == now)
        }
    }

    /// `memory.py`의 test_broken_or_linked_file_is_left_alone.
    @Test func brokenOrLinkedFileIsLeftAlone() async throws {
        try await withFolder { root in
            let folder = root.appending(path: "briefings")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appending(path: "memory.json")
            try Data(#"{"version":1,"people":"not a map"}"#.utf8).write(to: file)
            let store = store(root)
            await #expect(throws: MemoryError("메모리 파일의 모양이 다릅니다.")) { try await store.load() }
            await #expect(throws: MemoryError.self) { try await store.learn(MemoryProposal(facts: [.init(kind: .term, name: "DO", fields: [.note: "Device Owner"], source: "chat")]), myName: nil, now: now) }
            #expect(try String(contentsOf: file, encoding: .utf8) == #"{"version":1,"people":"not a map"}"#)

            try Data("not json".utf8).write(to: file)
            await #expect(throws: MemoryError("메모리 파일이 JSON이 아닙니다.")) { try await store.load() }

            try FileManager.default.removeItem(at: file)
            let target = folder.appending(path: "elsewhere.json")
            try Data(#"{"version":1}"#.utf8).write(to: target)
            try FileManager.default.createSymbolicLink(at: file, withDestinationURL: target)
            await #expect(throws: MemoryError("메모리 파일이 심볼릭 링크입니다. 실제 파일로 바꿔 주세요.")) {
                try await store.update { memory throws(MemoryError) in try memory.setMe([.team: "예시팀"]) }
            }
            #expect(try String(contentsOf: target, encoding: .utf8) == #"{"version":1}"#)
        }
    }

    @Test func importsTheOldMemoryOnce() async throws {
        try await withFolder { root in
            let legacy = root.appending(path: "state/briefing-memory.json")
            try FileManager.default.createDirectory(at: legacy.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: legacyFixture, to: legacy)
            let store = store(root, legacy: legacy)

            let imported = try await store.load()
            let day = LocalDay("2026-12-02")!
            #expect(imported.me == [.name: "홍길동", .team: "예시개발팀", .role: "iOS 개발"])
            #expect(imported.rules == [MemoryRule(text: "필요한 사람만 신청하면 되는 공지는 할 일에서 뺀다", at: day)])
            #expect(imported.people["김예시"] == MemoryEntry(fields: [.team: "예시개발팀", .role: "팀장"], author: .user, at: day))
            #expect(imported.people["박예시"] == MemoryEntry(fields: [.team: "예시 운영팀", .role: "팀장"], author: .briefing(source: .mail), at: day))
            #expect(imported.projects["예시-앱-개편"]?.fields == [.status: "진행", .myRole: "iOS 담당"])
            #expect(imported.terms["DO"]?.author == .briefing(source: .chat))
            #expect(imported.asks == [MemoryAsk(kind: .person, name: "천예시", missing: [.team, .role], at: at("2026-12-02T00:00:00+09:00"))])
            #expect(imported.muted == [MemoryTopic(kind: .term, name: "DA")])

            // 앱 파일을 쓴 뒤로는 기존 파일이 바뀌어도 다시 가져오지 않는다. 기존 파일은 그대로 둔다.
            #expect(FileManager.default.fileExists(atPath: root.appending(path: "briefings/memory.json").path))
            try Data(#"{"version":1,"rules":[]}"#.utf8).write(to: legacy)
            try await store.update { memory throws(MemoryError) in try memory.removeRule(number: 1) }
            #expect(try await store.load().rules.isEmpty)
            #expect(try await store.load().people.count == 2)
            #expect(try String(contentsOf: legacy, encoding: .utf8) == #"{"version":1,"rules":[]}"#)
        }
    }

    @Test func brokenOldMemoryStartsEmpty() async throws {
        try await withFolder { root in
            let legacy = root.appending(path: "briefing-memory.json")
            try Data(#"{"version":2}"#.utf8).write(to: legacy)
            let store = store(root, legacy: legacy)
            #expect(try await store.load() == Memory())
            #expect(!FileManager.default.fileExists(atPath: root.appending(path: "briefings/memory.json").path))
        }
    }

    @Test(arguments: [
        ([:], "/Users/me/.local/state/dooray/briefing-memory.json"),
        (["DOORAY_BRIEFING_MEMORY": "~/m.json"], "/Users/me/m.json"),
        (["XDG_STATE_HOME": "/s"], "/s/dooray/briefing-memory.json"),
        (["DOORAY_BRIEFING_STATE": "/c/team-briefing-v1.json", "XDG_STATE_HOME": "/s"], "/c/briefing-memory.json"),
        (["DOORAY_BRIEFING_MEMORY": "", "XDG_STATE_HOME": ""], "/Users/me/.local/state/dooray/briefing-memory.json"),
    ])
    func oldMemoryPathFollowsMemoryPy(environment: [String: String], expected: String) {
        #expect(LegacyMemory.file(environment: environment, home: "/Users/me").path == expected)
    }
}
