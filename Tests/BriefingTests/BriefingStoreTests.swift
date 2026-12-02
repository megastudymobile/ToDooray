// Author: JunyoungJung · 2026-12-02
import Foundation
import Testing
@testable import Briefing

/// `$TMPDIR` 아래 새 폴더에 만든 저장소. 끝나면 지운다.
private func withStore(_ body: (BriefingStore, URL) async throws -> Void) async throws {
    let root = URL.temporaryDirectory.appending(path: "BriefingStoreTests-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let directory = root.appending(path: "briefings")
    try await body(BriefingStore(directory: directory, timeZone: seoul), directory)
}

/// 서울 시각 정오의 행동 하나. `day`에 파일이 생긴다.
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
            // 다시 실행한 뒤처럼 같은 폴더를 쓰는 두 번째 저장소도 같은 날짜를 읽는다.
            let relaunched = BriefingStore(directory: directory, timeZone: seoul)
            #expect(try await relaunched.record(for: today).briefings == [morning])
        }
    }

    @Test func filesByTheDayInTheStoreTimeZone() async throws {
        try await withStore { store, _ in
            // 서울의 12월 2일 00:30은 UTC로는 아직 12월 1일이다.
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
            // 쓰기마다 만든 임시 파일이 남아 있지 않다.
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
            // 읽을 수 없는 파일도 이름이 날짜면 목록에 나온다. 여는 것은 호출하는 쪽의 일이다.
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

    /// 보관 기간마다 오늘부터 거꾸로 세어 남는 마지막 날짜. 요구 사항대로
    /// 30일은 30일 전 파일을 남기고 31일 전 파일을 지운다.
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
            // 다른 날짜는 그대로다.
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
