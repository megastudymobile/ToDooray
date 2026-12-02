// Author: JunyoungJung · 2026-12-02
import Foundation
import Testing
@testable import Briefing

/// A store in a fresh folder under `$TMPDIR`, removed afterwards.
private func withStore(_ body: (BriefingStore, URL) async throws -> Void) async throws {
    let root = URL.temporaryDirectory.appending(path: "BriefingStoreTests-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let directory = root.appending(path: "briefings")
    try await body(BriefingStore(directory: directory, timeZone: seoul), directory)
}

/// One action at noon, Seoul time, so `day` gets a file.
private func touch(_ store: BriefingStore, _ day: LocalDay) async throws {
    try await store.append(UserAction(.done(.task(postID: "1")), at: day.date(at: ClockTime("12:00")!, in: seoul)))
}

private func permissions(_ url: URL) throws -> Int {
    try #require(FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int)
}

private func isExcludedFromBackup(_ url: URL) throws -> Bool {
    try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true
}

private let today = day("2026-12-02")

private func isCorrupt(_ error: BriefingStoreError?, day expected: LocalDay) -> Bool {
    guard case .corrupt(let day, _) = error else { return false }
    return day == expected
}

@Suite struct BriefingStoreTests {
    @Test func writesAndReadsADay() async throws {
        try await withStore { store, directory in
            let morning = briefing([todo(.task(postID: "801"))], at: "2026-12-02T09:40:00+09:00")
            let done = UserAction(.done(.task(postID: "801")), at: at("2026-12-02T10:00:00+09:00"))
            try await store.append(morning)
            try await store.append(done)

            #expect(try await store.record(for: today) == DayRecord(day: today, briefings: [morning], actions: [done]))
            #expect(try await store.availableDays() == [today])
            // A second store on the same folder, as after a relaunch, reads the same day.
            let relaunched = BriefingStore(directory: directory, timeZone: seoul)
            #expect(try await relaunched.record(for: today).briefings == [morning])
        }
    }

    @Test func filesByTheDayInTheStoreTimeZone() async throws {
        try await withStore { store, _ in
            // 00:30 on December 2 in Seoul is still December 1 in UTC.
            try await store.append(briefing([todo(.task(postID: "1"))], at: "2026-12-01T15:30:00Z"))
            #expect(try await store.availableDays() == [today])
        }
    }

    @Test func aMissingDayIsEmpty() async throws {
        try await withStore { store, _ async throws in
            #expect(try await store.record(for: today) == DayRecord(day: today))
            #expect(try await store.availableDays() == [])
            #expect(try await store.reportedRefs(on: today) == [])
            #expect(try await store.prune(keeping: .today, today: today) == [])
        }
    }

    @Test func filesArePrivateAndOutOfBackup() async throws {
        try await withStore { store, directory in
            try await touch(store, today)
            try await touch(store, today)
            let file = directory.appending(path: "2026-12-02.json")
            #expect(try permissions(file) == 0o600)
            #expect(try permissions(directory) == 0o700)
            #expect(try isExcludedFromBackup(file))
            #expect(try isExcludedFromBackup(directory))
            // The temporary file of each write is gone.
            #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["2026-12-02.json"])
        }
    }

    @Test func listsDaysFromFileNamesOnly() async throws {
        try await withStore { store, directory in
            try await touch(store, day("2026-11-30"))
            try await touch(store, today)
            for name in ["notes.txt", "2026-02-30.json", "2026-12-01.json.bak", "2026-12-1.json"] {
                try Data("x".utf8).write(to: directory.appending(path: name))
            }
            // An unreadable file with a day name is still listed. Opening it is the caller's step.
            try Data("{".utf8).write(to: directory.appending(path: "2026-12-01.json"))
            #expect(try await store.availableDays() == [day("2026-11-30"), day("2026-12-01"), today])
        }
    }

    @Test func reportedRefsAreTheDaysTodoReferences() async throws {
        try await withStore { store, _ in
            try await store.append(briefing([todo(.task(postID: "1"), .comment(postID: "1", commentID: "2"))], at: "2026-12-02T09:40:00+09:00"))
            try await store.append(briefing([todo(.chat(roomID: "3", messageID: "4"))], at: "2026-12-02T15:00:00+09:00"))
            try await store.append(briefing([todo(.task(postID: "9"))], at: "2026-12-01T15:00:00+09:00"))
            #expect(try await store.reportedRefs(on: today) == [.task(postID: "1"), .comment(postID: "1", commentID: "2"), .chat(roomID: "3", messageID: "4")])
        }
    }

    /// The last day each retention keeps, counted back from today. From the requirement:
    /// 30 days keeps the file from 30 days ago and deletes the one from 31 days ago.
    @Test(arguments: [(Retention.today, 0), (.days7, 7), (.days30, 30), (.days90, 90), (.year1, 365)])
    func retentionKeepsItsBoundaryDay(_ retention: Retention, _ daysBack: Int) async throws {
        try await withStore { store, _ in
            let kept = today.adding(days: -daysBack)
            let gone = today.adding(days: -daysBack - 1)
            for day in Set([today, kept, gone]) { try await touch(store, day) }

            #expect(try await store.prune(keeping: retention, today: today) == [gone])
            #expect(try await store.availableDays() == Set([kept, today]).sorted())
        }
    }

    @Test func thirtyDaysOnDecemberSecondKeepsNovemberSecond() async throws {
        try await withStore { store, _ in
            for day in ["2026-11-01", "2026-11-02", "2026-12-02"] { try await touch(store, LocalDay(day)!) }
            try await store.prune(keeping: .days30, today: today)
            #expect(try await store.availableDays() == [day("2026-11-02"), today])
        }
    }

    @Test func shrinkingRetentionDeletesAtOnce() async throws {
        try await withStore { store, _ in
            for back in 0...40 { try await touch(store, today.adding(days: -back)) }
            try await store.prune(keeping: .days30, today: today)
            #expect(try await store.availableDays().count == 31)

            let deleted = try await store.prune(keeping: .days7, today: today)
            #expect(deleted == (8...30).reversed().map { today.adding(days: -$0) })
            #expect(try await store.availableDays() == (0...7).reversed().map { today.adding(days: -$0) })
        }
    }

    @Test func pruneAlsoDeletesOldCorruptFilesAndLeftoverTemporaryFiles() async throws {
        try await withStore { store, directory in
            try await touch(store, today)
            try Data("{".utf8).write(to: directory.appending(path: "2026-10-01.json"))
            try Data("{".utf8).write(to: directory.appending(path: ".2026-10-02.json.\(UUID().uuidString).tmp"))
            try Data("{".utf8).write(to: directory.appending(path: ".2026-12-02.json.\(UUID().uuidString).tmp"))

            #expect(try await store.prune(keeping: .days30, today: today) == [day("2026-10-01")])
            let left = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            #expect(left.count == 2 && left.contains("2026-12-02.json"))
        }
    }

    @Test func aCorruptFileIsReportedAndNeverOverwritten() async throws {
        try await withStore { store, directory in
            try await touch(store, day("2026-12-01"))
            let file = directory.appending(path: "2026-12-02.json")
            let garbage = Data("{\"version\": 1, \"day\": \"2026-12-02\", \"briefings\": [".utf8)
            try garbage.write(to: file)

            let readError = await #expect(throws: BriefingStoreError.self) { try await store.record(for: today) }
            #expect(isCorrupt(readError, day: today))
            let appendError = await #expect(throws: BriefingStoreError.self) {
                try await store.append(briefing([todo(.task(postID: "1"))], at: "2026-12-02T11:00:00+09:00"))
            }
            #expect(isCorrupt(appendError, day: today))
            await #expect(throws: BriefingStoreError.self) { try await touch(store, today) }
            await #expect(throws: BriefingStoreError.self) { try await store.reportedRefs(on: today) }

            #expect(try Data(contentsOf: file) == garbage)
            // Other days are unaffected.
            #expect(try await store.record(for: day("2026-12-01")).actions.count == 1)
        }
    }

    @Test func aFileHoldingAnotherDayIsCorrupt() async throws {
        try await withStore { store, directory in
            try await touch(store, day("2026-12-01"))
            let moved = directory.appending(path: "2026-12-02.json")
            try FileManager.default.copyItem(at: directory.appending(path: "2026-12-01.json"), to: moved)
            let before = try Data(contentsOf: moved)

            let error = await #expect(throws: BriefingStoreError.self) { try await store.record(for: today) }
            #expect(isCorrupt(error, day: today))
            await #expect(throws: BriefingStoreError.self) { try await touch(store, today) }
            #expect(try Data(contentsOf: moved) == before)
        }
    }

    @Test func aRecordItCannotReadBackIsNotWritten() async throws {
        try await withStore { store, directory in
            try await touch(store, today)
            let file = directory.appending(path: "2026-12-02.json")
            let before = try Data(contentsOf: file)
            let bad = UserAction(.done(.task(postID: "not-a-number")), at: at("2026-12-02T13:00:00+09:00"))

            let error = await #expect(throws: BriefingStoreError.self) { try await store.append(bad) }
            guard case .invalidRecord = error else { Issue.record("unexpected \(String(describing: error))"); return }
            #expect(try Data(contentsOf: file) == before)
        }
    }
}
