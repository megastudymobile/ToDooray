// Author: JunyoungJung · 2026-12-02
import Foundation

/// Dooray 메일 받은편지함을 읽기 전용으로 읽는다. 기존 CLI(`DoorayMailClient.kt`)와 기존 브리핑의
/// `collect_dooray.py mail`·`get`을 옮겼다.
///
/// - 연결: `imap.dooray.com:993` TLS. 호출마다 연결 하나를 열고 끝나면 `LOGOUT`으로 닫는다.
/// - 받은편지함은 `EXAMINE`으로만 연다. 서버가 읽기 전용으로 다루므로 읽음 표시가 바뀌지 않는다.
/// - 본문은 `BODY.PEEK[]`로, 앞의 `bodyByteLimit`바이트만 받는다. 메일을 지우거나 플래그를 바꾸거나
///   보내는 명령은 없다.
/// - 메일 ID는 기존 브리핑과 같은 `UIDVALIDITY:UID`다(`ItemRef.mail`).
public struct MailClient: Sendable {
    /// 한 번에 목록 정보를 받는 메일 수와 최대 묶음 수. 기존 브리핑과 같이 35통씩 네 번까지다.
    public static let pageSize = 35
    public static let pageLimit = 4
    public static var scanLimit: Int { pageSize * pageLimit }
    /// 본문을 받는 최대 바이트. 큰 첨부가 붙은 메일도 앞부분의 본문 파트는 이 안에 든다.
    static let bodyByteLimit = 256 * 1024

    public let account: MailAccount
    private let timeZone: TimeZone
    private let connect: @Sendable (MailAccount) async throws(MailError) -> any IMAPLink

    /// `timeout`은 연결과 응답 하나를 기다리는 시간이다.
    public init(account: MailAccount, timeout: Duration = .seconds(20), timeZone: TimeZone = .current) {
        self.init(account: account, timeZone: timeZone) { account async throws(MailError) -> any IMAPLink in
            try await NetworkLink.open(host: account.host, port: account.port, timeout: timeout)
        }
    }

    /// 테스트가 저장한 대화를 되풀이하는 연결을 넘긴다.
    init(account: MailAccount, timeZone: TimeZone, connect: @escaping @Sendable (MailAccount) async throws(MailError) -> any IMAPLink) {
        self.account = account
        self.timeZone = timeZone
        self.connect = connect
    }

    /// 연결 확인: 로그인해서 받은편지함을 읽기 전용으로 열 수 있는지. 받은편지함의 메일 수를 돌려준다.
    public func check() async throws(MailError) -> Int {
        try await withInbox { _, inbox async throws(MailError) in inbox.exists }
    }

    /// `since` 이후에 받은 메일의 목록 정보. 본문은 읽지 않는다.
    public func search(since: Date, now: Date = Date()) async throws(MailError) -> MailScan {
        try await withInbox { session, inbox async throws(MailError) in
            try await scan(session, inbox: inbox, since: since, now: now)
        }
    }

    /// 메일 본문의 앞부분. `uidValidity`가 지금 받은편지함의 값과 다르면 `staleUIDValidity`다. 지워진
    /// 메일은 결과에서 빠진다. 결과는 `uids` 순서다.
    public func read(uids: [String], uidValidity: String) async throws(MailError) -> [MailBody] {
        try await withInbox { session, inbox async throws(MailError) in
            guard String(inbox.uidValidity) == uidValidity else { throw .staleUIDValidity }
            return try await bodies(session, uids: uids.compactMap(UInt32.init))
        }
    }

    /// 목록 정보를 읽고, 최근에 받은 `bodyLimit`통은 본문까지 붙인다. 연결 하나로 한다. 감시와 전체
    /// 브리핑이 쓴다.
    public func collect(since: Date, now: Date = Date(), bodyLimit: Int) async throws(MailError) -> MailScan {
        try await withInbox { session, inbox async throws(MailError) in
            let found = try await scan(session, inbox: inbox, since: since, now: now)
            let newest = found.messages.prefix(max(0, bodyLimit)).map(\.uid)
            let read = Dictionary(try await bodies(session, uids: newest.compactMap(UInt32.init)).map { ($0.uid, $0) }) { first, _ in first }
            return MailScan(
                uidValidity: found.uidValidity,
                messages: found.messages.map { $0.with(body: read[$0.uid]) },
                complete: found.complete,
                since: found.since,
                checkedAt: found.checkedAt
            )
        }
    }

    // MARK: 세션

    /// 연결하고 로그인해서 받은편지함을 읽기 전용으로 연 뒤 `work`를 한다. 끝나면 실패해도 닫는다.
    func withInbox<T>(_ work: (IMAPSession, SelectedMailbox) async throws(MailError) -> T) async throws(MailError) -> T {
        let link = try await connect(account)
        let session = IMAPSession(link: link)
        do {
            try await session.readGreeting()
            try await session.login(address: account.address, password: account.password)
            let inbox = try await session.examineInbox()
            let result = try await work(session, inbox)
            await session.logout()
            return result
        } catch {
            await link.close()
            throw error
        }
    }

    /// 받은 날짜로 후보를 찾고, 최근 것부터 35통씩 받은 시각을 확인한다. 묶음 안에 `since`보다 오래된
    /// 메일이 있으면 멈춘다. 네 묶음을 봐도 오래된 메일에 닿지 않았으면 `complete`가 false다.
    func scan(_ session: IMAPSession, inbox: SelectedMailbox, since: Date, now: Date) async throws(MailError) -> MailScan {
        // SINCE는 시각 없이 날짜만 비교하고, 서버의 시간대를 쓴다. 하루 앞부터 찾고 받은 시각으로 거른다.
        let searchDay = since.addingTimeInterval(-24 * 60 * 60)
        let candidates = try await session.uidSearch("SINCE \(Self.searchDate(searchDay, timeZone: timeZone))").sorted(by: >)
        let uidValidity = String(inbox.uidValidity)
        var messages: [MailMessage] = []
        var complete = true
        var start = 0
        for page in 0..<Self.pageLimit {
            let chunk = Array(candidates[start..<min(start + Self.pageSize, candidates.count)])
            guard !chunk.isEmpty else { break }
            start += chunk.count
            let fetched = try await session.uidFetch(chunk, items: "(UID INTERNALDATE FLAGS ENVELOPE)")
            var reachedOlder = false
            for uid in chunk {
                guard let attributes = fetched[uid], let message = Self.message(uid: uid, uidValidity: uidValidity, attributes) else { continue }
                if message.receivedAt < since {
                    reachedOlder = true
                } else if message.receivedAt <= now {
                    messages.append(message)
                }
            }
            if reachedOlder { break }
            if page == Self.pageLimit - 1, start < candidates.count { complete = false }
        }
        messages.sort { ($0.receivedAt, UInt32($0.uid) ?? 0) > ($1.receivedAt, UInt32($1.uid) ?? 0) }
        return MailScan(uidValidity: uidValidity, messages: messages, complete: complete, since: since, checkedAt: now)
    }

    /// `BODY.PEEK[]`로 원문의 앞부분을 받아 본문을 꺼낸다. `\Seen`은 바뀌지 않는다.
    func bodies(_ session: IMAPSession, uids: [UInt32]) async throws(MailError) -> [MailBody] {
        guard !uids.isEmpty else { return [] }
        let fetched = try await session.uidFetch(uids, items: "(UID BODY.PEEK[]<0.\(Self.bodyByteLimit)>)")
        return uids.compactMap { uid in
            guard let attributes = fetched[uid],
                  let raw = attributes.first(where: { $0.key.hasPrefix("BODY[]") })?.value.bytes else { return nil }
            return MIMEText.body(uid: String(uid), raw: raw, rawTruncated: raw.count >= Self.bodyByteLimit)
        }
    }

    // MARK: 응답 해석

    /// FETCH 응답 하나를 목록 정보로. UID와 받은 시각이 없으면 nil.
    static func message(uid: UInt32, uidValidity: String, _ attributes: [String: IMAPValue]) -> MailMessage? {
        guard let dateBytes = attributes["INTERNALDATE"]?.bytes,
              let receivedAt = internalDate(String(decoding: dateBytes, as: UTF8.self)) else { return nil }
        let flags = attributes["FLAGS"]?.list?.compactMap(\.atom) ?? []
        let envelope = attributes["ENVELOPE"]?.list ?? []
        // ENVELOPE: (날짜 제목 보낸이 sender reply-to 받는이 참조 숨은참조 in-reply-to message-id)
        let subject = envelope.count > 1 ? envelope[1].bytes.map(MIMEText.header) ?? "" : ""
        let from = envelope.count > 2 ? firstAddress(envelope[2]) : ""
        return MailMessage(
            uidValidity: uidValidity,
            uid: String(uid),
            receivedAt: receivedAt,
            from: clipped(from, limit: 200),
            subject: clipped(subject, limit: 500),
            seen: flags.contains { $0.caseInsensitiveCompare("\\Seen") == .orderedSame }
        )
    }

    /// 주소 목록의 첫 사람. `이름 <메일>` 또는 메일만. 그룹 표시(RFC 3501의 host가 NIL인 항목)는 건너뛴다.
    static func firstAddress(_ value: IMAPValue) -> String {
        for address in value.list ?? [] {
            guard let parts = address.list, parts.count == 4, let host = parts[3].bytes else { continue }
            let mailbox = parts[2].bytes.map { String(decoding: $0, as: UTF8.self) } ?? ""
            let email = "\(mailbox)@\(String(decoding: host, as: UTF8.self))"
            let name = parts[0].bytes.map(MIMEText.header)?.trimmingCharacters(in: .whitespaces) ?? ""
            return name.isEmpty ? email : "\(name) <\(email)>"
        }
        return ""
    }

    /// `02-Dec-2026 09:12:00 +0900`. 날짜가 한 자리면 앞이 공백일 수 있다.
    static func internalDate(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "d-MMM-yyyy HH:mm:ss Z"
        return formatter.date(from: text.trimmingCharacters(in: .whitespaces))
    }

    /// SEARCH의 날짜: `1-Dec-2026`.
    static func searchDate(_ date: Date, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "d-MMM-yyyy"
        return formatter.string(from: date)
    }
}
