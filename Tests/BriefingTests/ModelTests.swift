// Author: JunyoungJung · 2026-12-02
import Foundation
import Testing
@testable import Briefing

@Suite struct ItemRefTests {
    static let valid: [(String, ItemRef)] = [
        ("task:801", .task(postID: "801")),
        ("comment:801:901", .comment(postID: "801", commentID: "901")),
        ("chat:123:456", .chat(roomID: "123", messageID: "456")),
        ("mail:10:25", .mail(uidValidity: "10", uid: "25")),
        ("slack:CEXAMPLE:946859400.000001", .slack(channelID: "CEXAMPLE", ts: "946859400.000001")),
        ("task:4000000000000000001", .task(postID: "4000000000000000001")),
    ]

    @Test(arguments: valid)
    func roundTripsThroughOneString(_ text: String, _ ref: ItemRef) throws {
        #expect(ItemRef(text) == ref)
        #expect(ref.description == text)
        let json = try encodeJSON([ref])
        #expect(String(decoding: json, as: UTF8.self) == "[\"\(text)\"]")
        #expect(try decodeJSON([ItemRef].self, from: json) == [ref])
    }

    @Test(arguments: [
        "", "task", "task:", "task:abc", "task:801:901", "task:-1", "task: 801", "task:801 ", " task:801",
        "task:8O1", "task:٨٠١", "TASK:801", "note:801",
        "comment:801", "comment:801:", "comment::901", "comment:801:901:1",
        "chat:123", "chat:123:abc", "mail:10", "mail:10:25:1",
        "slack:CEXAMPLE", "slack:cexample:946859400.000001", "slack:C-1:946859400.000001",
        "slack:CEXAMPLE:946859400", "slack:CEXAMPLE:946859400.", "slack:CEXAMPLE:.000001", "slack:CEXAMPLE:1.2.3",
    ])
    func rejectsAnythingElse(_ text: String) throws {
        #expect(ItemRef(text) == nil)
        #expect(throws: DecodingError.self) {
            try decodeJSON([ItemRef].self, from: try encodeJSON([text]))
        }
    }

    @Test func refusesToEncodeAnIDItCannotReadBack() {
        #expect(throws: EncodingError.self) { try encodeJSON([ItemRef.task(postID: "abc")]) }
        #expect(throws: EncodingError.self) { try encodeJSON([ItemRef.chat(roomID: "1:2", messageID: "3")]) }
    }

    @Test func knowsItsSource() {
        #expect(ItemRef.comment(postID: "1", commentID: "2").source == .task)
        #expect(ItemRef.slack(channelID: "C1", ts: "1.2").source == .slack)
    }
}

@Suite struct LocalDayTests {
    @Test func parsesOnlyRealDays() {
        #expect(LocalDay("2026-12-02") == LocalDay(year: 2026, month: 12, day: 2))
        #expect(LocalDay("2028-02-29") != nil)
        for bad in ["2026-02-29", "2026-13-01", "2026-00-10", "2026-12-32", "2026-1-02", "26-12-02", "2026/12/02", "2026-12-02 ", "２０２６-12-02", ""] {
            #expect(LocalDay(bad) == nil, "\(bad)")
        }
    }

    @Test func isTheWallClockDayInTheGivenTimeZone() {
        let instant = at("2026-12-01T15:30:00Z")
        #expect(LocalDay(containing: instant, in: seoul).description == "2026-12-02")
        #expect(LocalDay(containing: instant, in: .gmt).description == "2026-12-01")
    }

    @Test func countsDaysAcrossMonthsYearsAndDaylightSaving() {
        #expect(day("2026-12-02").adding(days: -30) == day("2026-11-02"))
        #expect(day("2026-03-01").adding(days: -1) == day("2026-02-28"))
        #expect(day("2026-12-31").adding(days: 1) == day("2027-01-01"))
        #expect(day("2026-03-07").adding(days: 2) == day("2026-03-09"))
    }

    @Test func knowsItsWeekday() {
        #expect(day("2000-01-03").weekday == .mon)
        #expect(day("2000-01-08").weekday == .sat)
        #expect(day("2000-01-09").weekday == .sun)
    }

    @Test func ordersByDate() {
        #expect(day("2026-11-30") < day("2026-12-01"))
        #expect(day("2025-12-31") < day("2026-01-01"))
    }
}

@Suite struct RecordShapeTests {
    @Test func aTodoNeedsAReference() throws {
        #expect(Todo(refs: [], title: "t", nextAction: "a", place: "p", receivedAt: .now) == nil)
        let empty = #"{"refs":[],"title":"t","nextAction":"a","place":"p","receivedAt":"2026-12-02T01:00:00Z"}"#
        #expect(throws: DecodingError.self) { try decodeJSON(Todo.self, from: empty) }
    }

    @Test func aDigestSavedBeforeItHadReferencesHasNone() throws {
        let digest = try decodeJSON(Digest.self, from: #"{"source":"chat","place":"FE 방","text":"배포 일정 공유"}"#)
        #expect(digest == Digest(source: .chat, place: "FE 방", text: "배포 일정 공유"))
        #expect(digest.refs.isEmpty)
    }

    @Test func aDayRecordRoundTrips() throws {
        let full = Briefing(
            kind: .full,
            createdAt: at("2026-12-02T13:30:00+09:00"),
            runner: .codex,
            todos: [todo(.task(postID: "801"), .comment(postID: "801", commentID: "901"))],
            handled: [Handled(refs: [.chat(roomID: "1", messageID: "2")], summary: "답함", evidence: "13:01 답장", place: "FE 방")],
            digests: [Digest(source: .slack, place: "#general", text: "배포 일정 공유", refs: [.slack(channelID: "CGEN", ts: "1796196000.000100")])],
            coverage: Coverage(checked: [.slack: 12, .task: 3], unavailable: [.mail: "IMAP 꺼짐"], partial: ["FE 방 앞부분"])
        )
        let record = DayRecord(
            day: day("2026-12-02"),
            briefings: [full],
            actions: [UserAction(.done(.task(postID: "801")), at: at("2026-12-02T14:00:00+09:00")),
                      UserAction(.undo(.task(postID: "801")), at: at("2026-12-02T14:01:00+09:00"))]
        )
        let json = try encodeJSON(record)
        #expect(try decodeJSON(DayRecord.self, from: json) == record)

        let text = String(decoding: json, as: UTF8.self)
        #expect(text.contains(#""checked":{"slack":12,"task":3}"#))
        #expect(text.contains(#""unavailable":{"mail":"IMAP 꺼짐"}"#))
        #expect(text.contains(#"{"action":"done","at":"2026-12-02T05:00:00Z","ref":"task:801"}"#))
        #expect(text.contains(#""day":"2026-12-02""#))
        #expect(text.contains(#""version":1"#))
    }

    @Test func aTodoKeepsItsWrittenDueAndItsDeadline() throws {
        let todo = try #require(Todo(
            refs: [.task(postID: "801")], title: "검토", nextAction: "답장", due: "12/3(목) 14:00",
            dueAt: at("2026-12-03T14:00:00+09:00"), place: "FE", receivedAt: at("2026-12-02T10:00:00+09:00")
        ))
        let json = try encodeJSON(todo)
        #expect(String(decoding: json, as: UTF8.self).contains(#""dueAt":"2026-12-03T05:00:00Z""#))
        #expect(try decodeJSON(Todo.self, from: json) == todo)
    }

    @Test func aTodoWrittenBeforeDueAtStillLoads() throws {
        // `dueAt`이 생기기 전의 파일. 기한은 글로만 남고 기한 시각은 없다.
        let old = #"{"refs":["task:801"],"title":"t","nextAction":"a","due":"2026-12-03","place":"p","receivedAt":"2026-12-02T01:00:00Z"}"#
        let todo = try decodeJSON(Todo.self, from: old)
        #expect(todo.due == "2026-12-03")
        #expect(todo.dueAt == nil)
    }

    @Test func reportedRefsAreEveryTodoReferenceOfTheDay() {
        let record = DayRecord(day: day("2026-12-02"), briefings: [
            briefing([todo(.task(postID: "1"), .comment(postID: "1", commentID: "2"))]),
            briefing([todo(.chat(roomID: "3", messageID: "4")), todo(.task(postID: "1"))]),
        ])
        #expect(record.reportedRefs == [.task(postID: "1"), .comment(postID: "1", commentID: "2"), .chat(roomID: "3", messageID: "4")])
    }

    @Test func rejectsAnUnknownFileVersion() throws {
        let text = #"{"version":2,"day":"2026-12-02","briefings":[],"actions":[]}"#
        #expect(throws: DecodingError.self) { try decodeJSON(DayRecord.self, from: text) }
    }
}
