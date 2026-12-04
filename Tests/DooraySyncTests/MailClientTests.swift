// Author: JunyoungJung · 2026-12-02
import Foundation
import Testing
@testable import DooraySync

/// 저장한 IMAP 대화(`fixtures/mail/session-*.txt`)로 메일 클라이언트를 돌린다.
@Suite struct MailClientTests {
    /// 직전 근무일 퇴근(12/1 18:30)부터 지금(12/2 10:00)까지.
    let since = mailDate("2026-12-01T18:30:00+09:00")
    let now = mailDate("2026-12-02T10:00:00+09:00")

    @Test func searchReadsEnvelopesAndStopsAtOlderMail() async throws {
        let link = try ScriptedIMAPLink(fixture: "session-search.txt")
        let scan = try await scriptedClient(link).search(since: since, now: now)

        #expect(link.mismatches.isEmpty)
        #expect(link.finished)
        #expect(scan.uidValidity == "1700000001")
        #expect(scan.complete)
        let inbox = try await scriptedClient(try ScriptedIMAPLink(fixture: "session-search.txt")).withInbox { _, inbox async throws(MailError) in inbox }
        #expect(inbox == SelectedMailbox(uidValidity: 1_700_000_001, exists: 172, readOnly: true))
        #expect(scan.messages.map(\.uid) == ["904", "903", "901"])

        let notice = scan.messages[0]
        // EUC-KR 인코딩 낱말 두 개에 한 글자가 나뉘어 있다.
        #expect(notice.subject == "[공지] 12월 정기 점검 안내")
        #expect(notice.from == "sender@example.com")
        #expect(notice.seen == false)
        #expect(notice.receivedAt == mailDate("2026-12-02T09:41:07+09:00"))
        #expect(notice.body == nil)

        // 리터럴로 온 제목(괄호와 따옴표), 그룹 표시 뒤의 보낸 사람, 이름 안의 괄호.
        let literal = scan.messages[1]
        #expect(literal.subject == "리터럴 제목 (괄호) \"따옴표\"")
        #expect(literal.from == "박팀장 (기획) <lead@example.com>")
        #expect(literal.seen)
        #expect(literal.receivedAt == mailDate("2026-12-02T08:05:00+09:00"))

        // 따옴표 문자열 안의 \" 와 \\, 인코딩 낱말로 된 이름.
        let escaped = scan.messages[2]
        #expect(escaped.subject == "Re: \"긴급\" 경로 C:\\temp")
        #expect(escaped.from == "김예시 <kim@example.com>")
        #expect(escaped.seen == false)
    }

    @Test func sendsOnlyReadOnlyCommands() async throws {
        let link = try ScriptedIMAPLink(fixture: "session-collect.txt")
        _ = try await scriptedClient(link).collect(since: since, now: now, bodyLimit: 5)

        #expect(link.mismatches.isEmpty)
        let verbs = link.sentLines.map { $0.split(separator: " ").dropFirst().prefix(2).joined(separator: " ") }
        for verb in verbs {
            #expect(["LOGIN \"me@example.com\"", "EXAMINE INBOX", "UID SEARCH", "UID FETCH", "LOGOUT"].contains(verb), "\(verb)")
        }
        let fetches = link.sentLines.filter { $0.contains("FETCH") }
        #expect(fetches.allSatisfy { !$0.contains("BODY[") && !$0.contains("RFC822") })
        #expect(fetches.contains { $0.contains("BODY.PEEK[]<0.262144>") })
        #expect(!link.sentLines.contains { $0.contains("STORE") || $0.contains("SELECT") || $0.contains("EXPUNGE") })
    }

    @Test func collectAttachesBodiesOfNewestMail() async throws {
        let link = try ScriptedIMAPLink(fixture: "session-collect.txt")
        let scan = try await scriptedClient(link).collect(since: since, now: now, bodyLimit: 5)

        #expect(link.finished)
        let body = try #require(scan.messages.first?.body)
        #expect(body.uid == "904")
        #expect(body.text == "재현 결과를 공유드립니다.\n로그인 화면에서 두 번째 시도에 오류가 납니다.")
        #expect(body.fromHTML == false)
        #expect(body.truncated == false)
    }

    @Test func rejectedLoginIsAuthFailure() async throws {
        let link = try ScriptedIMAPLink(fixture: "session-auth-failed.txt")
        await #expect(throws: MailError.authFailed) {
            try await scriptedClient(link).check()
        }
        #expect(link.isClosed)
    }

    @Test func stopsAfterFourPagesAndMarksIncomplete() async throws {
        let link = try ScriptedIMAPLink(fixture: "session-many.txt")
        // 150통이 09:00~11:29에 왔다.
        let scan = try await scriptedClient(link).search(since: since, now: mailDate("2026-12-02T12:00:00+09:00"))

        #expect(link.mismatches.isEmpty)
        #expect(scan.messages.count == MailClient.scanLimit)
        #expect(scan.messages.first?.uid == "1150")
        #expect(scan.complete == false)
    }

    @Test func staleUIDValidityRefusesToRead() async throws {
        let link = try ScriptedIMAPLink(fixture: "session-stale.txt")
        await #expect(throws: MailError.staleUIDValidity) {
            try await scriptedClient(link).read(uids: ["904"], uidValidity: "1700000001")
        }
    }

    @Test func passwordNeverAppearsInDescriptions() {
        let password = MailPassword("fixture-secret")!
        let account = MailAccount(address: "me@example.com", password: password)!
        #expect(!"\(password)".contains("fixture-secret"))
        #expect(!String(reflecting: password).contains("fixture-secret"))
        #expect(!"\(account)".contains("fixture-secret"))
        #expect(!String(reflecting: account).contains("fixture-secret"))
    }

    @Test func accountChecks() {
        #expect(MailAccount.check(address: "me@example.com", host: "imap.dooray.com", port: 993) == nil)
        #expect(MailAccount.check(address: "me", host: "imap.dooray.com", port: 993) == .address)
        #expect(MailAccount.check(address: "me@example.com", host: "imap dooray.com", port: 993) == .host)
        #expect(MailAccount.check(address: "me@example.com", host: "imap.dooray.com", port: 0) == .port)
        #expect(MailPassword("line\nbreak") == nil)
        #expect(MailPassword("") == nil)
    }
}

/// 응답 문법: 리터럴, 중첩 괄호, 따옴표 이스케이프, 나뉘어 도착한 바이트.
@Suite struct IMAPResponseTests {
    @Test func framingWaitsForWholeLiteral() throws {
        let response = Array("* 1 FETCH (UID 7 BODY[]<0> {12}\r\nhello\r\nworld)\r\nT1 OK done\r\n".utf8)
        var framing = IMAPFraming()
        var frames: [[UInt8]] = []
        // 한 바이트씩 도착해도 응답 경계는 같다.
        for byte in response {
            framing.append([byte])
            while let frame = try framing.next() { frames.append(frame) }
        }
        #expect(frames.count == 2)
        guard case .fetch(let attributes) = try IMAPResponse.parse(frames[0]) else {
            Issue.record("not a fetch")
            return
        }
        #expect(attributes["UID"] == .atom("7"))
        #expect(attributes["BODY[]<0>"] == .string(Array("hello\r\nworld".utf8)))
        #expect(try IMAPResponse.parse(frames[1]) == .tagged(tag: "T1", status: .ok, code: nil))
    }

    @Test func nestedListsAndSectionNames() throws {
        let line = Array("* 3 FETCH (BODY[HEADER.FIELDS (SUBJECT FROM)] {4}\r\nabcd FLAGS (\\Seen (x (y))) UID 9)".utf8)
        guard case .fetch(let attributes) = try IMAPResponse.parse(line) else {
            Issue.record("not a fetch")
            return
        }
        #expect(attributes["BODY[HEADER.FIELDS (SUBJECT FROM)]"] == .string(Array("abcd".utf8)))
        #expect(attributes["FLAGS"] == .list([.atom("\\Seen"), .list([.atom("x"), .list([.atom("y")])])]))
        #expect(attributes["UID"] == .atom("9"))
    }

    @Test func statusCodesAndSearch() throws {
        #expect(try IMAPResponse.parse(Array("* OK [UIDVALIDITY 42] valid".utf8)) == .status(.ok, code: "UIDVALIDITY 42"))
        #expect(try IMAPResponse.parse(Array("T1 NO [AUTHENTICATIONFAILED] nope".utf8)) == .tagged(tag: "T1", status: .no, code: "AUTHENTICATIONFAILED"))
        #expect(try IMAPResponse.parse(Array("* SEARCH 1 22 333".utf8)) == .search([1, 22, 333]))
        #expect(try IMAPResponse.parse(Array("* SEARCH".utf8)) == .search([]))
        #expect(try IMAPResponse.parse(Array("* 5 EXISTS".utf8)) == .exists(5))
        #expect(try IMAPResponse.parse(Array("+ go ahead".utf8)) == .continuation)
    }

    @Test func malformedInputThrows() {
        #expect(throws: MailError.self) { try IMAPResponse.parse(Array("* 1 FETCH (UID 1 \"unclosed".utf8)) }
        #expect(throws: MailError.self) { try IMAPResponse.parse(Array("* 1 FETCH (UID 1 BODY[] {9}\r\nshort)".utf8)) }
        #expect(throws: MailError.self) { try IMAPResponse.parse(Array("* 1 FETCH (UID)".utf8)) }
    }

    @Test func astringQuotesOrUsesLiteral() {
        guard case .text(let quoted) = IMAPSession.astring("pa\"ss\\word") else {
            Issue.record("expected quoted")
            return
        }
        #expect(quoted == "\"pa\\\"ss\\\\word\"")
        guard case .literal(let bytes) = IMAPSession.astring("비밀") else {
            Issue.record("expected literal")
            return
        }
        #expect(bytes == Array("비밀".utf8))
    }

    @Test func internalDateAndSearchDate() {
        #expect(MailClient.internalDate(" 2-Dec-2026 08:05:00 +0900") == mailDate("2026-12-02T08:05:00+09:00"))
        #expect(MailClient.internalDate("02-Dec-2026 23:59:59 -0500") == mailDate("2026-12-03T04:59:59Z"))
        #expect(MailClient.searchDate(mailDate("2026-11-30T18:30:00+09:00"), timeZone: TimeZone(identifier: "Asia/Seoul")!) == "30-Nov-2026")
    }
}
