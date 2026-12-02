// Author: JunyoungJung · 2026-12-02
import Foundation
import Testing
@testable import Briefing
@testable import DooraySync

/// 실제 Dooray 메일 계정으로 연결, 검색, 본문 읽기를 한 번 해 보고, 본문을 읽은 메일이 여전히 읽지
/// 않음인지 `\Seen` 플래그로 확인한다. `TODOORAY_LIVE_MAIL`이 있을 때만 돈다.
///
///     TODOORAY_LIVE_MAIL=1 swift test --filter MailLiveTests
///
/// 계정은 기존 CLI의 `~/.config/dooray/config.json`(`DOORAY_MAIL_USERNAME`, `DOORAY_MAIL_PASSWORD`)에서
/// 이 프로세스 안으로만 읽는다. 주소, 비밀번호, 제목, 보낸 사람, 본문은 출력하지 않고 건수와 플래그만
/// 출력한다.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["TODOORAY_LIVE_MAIL"] != nil))
struct MailLiveTests {
    enum LiveError: Error {
        case noAccount
    }

    private func account() throws -> MailAccount {
        let url = URL.homeDirectory.appending(path: ".config/dooray/config.json")
        guard let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any],
              let address = object["DOORAY_MAIL_USERNAME"] as? String,
              let password = (object["DOORAY_MAIL_PASSWORD"] as? String).flatMap(MailPassword.init),
              let account = MailAccount(address: address, password: password) else { throw LiveError.noAccount }
        return account
    }

    private func seen(_ client: MailClient, uid: UInt32) async throws -> Bool? {
        try await client.withInbox { session, _ async throws(MailError) in
            let flags = try await session.uidFetch([uid], items: "(UID FLAGS)")[uid]?["FLAGS"]?.list?.compactMap(\.atom)
            return flags.map { $0.contains { $0.caseInsensitiveCompare("\\Seen") == .orderedSame } }
        }
    }

    @Test func connectSearchAndPeekLeavesMailUnread() async throws {
        let client = MailClient(account: try account())
        let now = Date()
        let since = WorkHours.standard.previousWorkEnd(before: now, in: .current)

        let inbox = try await client.withInbox { _, inbox async throws(MailError) in inbox }
        print("live-mail: connected inbox=\(inbox.exists) examine-read-only=\(inbox.readOnly)")
        #expect(inbox.readOnly)

        let scan = try await client.search(since: since, now: now)
        let unread = scan.messages.filter { !$0.seen }
        print("live-mail: since-previous-work-end messages=\(scan.messages.count) unread=\(unread.count) complete=\(scan.complete)")
        // 제목과 보낸 사람이 풀렸는지 건수로만 본다: 남은 인코딩 낱말, 대체 문자, 빈 값.
        let subjects = scan.messages.map(\.subject)
        print("live-mail: subjects encodedLeft=\(subjects.filter { $0.contains("=?") }.count) replacement=\(subjects.filter { $0.contains("\u{FFFD}") }.count) empty=\(subjects.filter(\.isEmpty).count) fromEmpty=\(scan.messages.filter(\.from.isEmpty).count)")

        // 직전 퇴근 뒤의 안 읽은 메일이 없으면 받은편지함에서 가장 최근의 안 읽은 메일로 확인한다.
        var target = unread.first.flatMap { UInt32($0.uid) }
        if target == nil {
            target = try await client.withInbox { session, _ async throws(MailError) in
                try await session.uidSearch("UNSEEN").max()
            }
            print("live-mail: fallback-unseen-in-inbox=\(target != nil)")
        }
        guard let uid = target else {
            print("live-mail: no unread mail in the inbox; peek check skipped")
            // 본문 해석만 실제 메일로 확인한다. 이미 읽은 메일이고 연결은 읽기 전용이다.
            let collected = try await client.collect(since: since, now: now, bodyLimit: MailClient.bodiesPerScan)
            let bodies = collected.messages.compactMap(\.body)
            print("live-mail: bodies tagLeft=\(bodies.filter { $0.text.contains(/<[a-zA-Z\/!]/) }.count) urlLeft=\(bodies.filter { $0.text.contains("http") }.count) replacement=\(bodies.filter { $0.text.contains("\u{FFFD}") }.count) entityLeft=\(bodies.filter { $0.text.contains(/&[a-zA-Z#][a-zA-Z0-9]*;/) }.count)")
            print("live-mail: collect bodies=\(bodies.count) nonEmpty=\(bodies.filter { !$0.text.isEmpty }.count) fromHTML=\(bodies.filter(\.fromHTML).count) truncated=\(bodies.filter(\.truncated).count) maxCharacters=\(bodies.map(\.text.count).max() ?? 0)")
            return
        }

        let before = try await seen(client, uid: uid)
        let bodies = try await client.read(uids: [String(uid)], uidValidity: scan.uidValidity)
        let after = try await seen(client, uid: uid)
        let body = bodies.first
        print("live-mail: read bodies=\(bodies.count) characters=\(body?.text.count ?? 0) fromHTML=\(body?.fromHTML ?? false) truncated=\(body?.truncated ?? false)")
        print("live-mail: seen-before=\(before.map(String.init) ?? "unknown") seen-after=\(after.map(String.init) ?? "unknown")")

        #expect(bodies.count == 1)
        #expect(before == false)
        #expect(after == false)
    }
}
