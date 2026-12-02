// Author: JunyoungJung · 2026-12-02
import Foundation
@testable import DooraySync

let mailFixtures = fixturesRoot.appending(path: "mail")

/// `fixtures/mail/session-*.txt`의 대화를 되풀이하는 서버. `S: `줄은 서버가 보내는 바이트(줄마다
/// CRLF를 붙인다), `C: `줄은 앱이 보내야 하는 명령 한 줄이다. 앱이 다른 명령을 보내면 그 자리에서
/// 실패하고 `mismatches`에 남긴다.
final class ScriptedIMAPLink: IMAPLink, @unchecked Sendable {
    enum Step: Equatable {
        case server([UInt8])
        case client(String)
    }

    private let lock = NSLock()
    private var steps: [Step]
    private var pendingClient: [UInt8] = []
    private var sent: [String] = []
    private var wrong: [String] = []
    private var closed = false

    init(fixture name: String) throws {
        let text = try String(contentsOf: mailFixtures.appending(path: name), encoding: .utf8)
        var steps: [Step] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) where !line.isEmpty {
            let content = String(line.dropFirst(3))
            if line.hasPrefix("S: ") {
                let bytes = Array(content.utf8) + [0x0d, 0x0a]
                if case .server(let previous) = steps.last {
                    steps[steps.count - 1] = .server(previous + bytes)
                } else {
                    steps.append(.server(bytes))
                }
            } else if line.hasPrefix("C: ") {
                steps.append(.client(content))
            }
        }
        self.steps = steps
    }

    /// 앱이 보낸 명령 줄. 순서대로.
    var sentLines: [String] { lock.withLock { sent } }
    var mismatches: [String] { lock.withLock { wrong } }
    var isClosed: Bool { lock.withLock { closed } }
    /// 대화가 끝까지 갔는지.
    var finished: Bool { lock.withLock { steps.isEmpty } }

    func send(_ bytes: [UInt8]) async throws(MailError) {
        let failure: MailError? = lock.withLock {
            pendingClient += bytes
            while let newline = pendingClient.firstIndex(of: 0x0a) {
                let line = String(decoding: pendingClient[..<newline], as: UTF8.self).trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
                pendingClient.removeSubrange(...newline)
                sent.append(line)
                guard case .client(let expected) = steps.first, expected == line else {
                    wrong.append(line)
                    return .malformed("unexpected command")
                }
                steps.removeFirst()
            }
            return nil
        }
        if let failure { throw failure }
    }

    func receive() async throws(MailError) -> [UInt8] {
        let result: Result<[UInt8], MailError> = lock.withLock {
            switch steps.first {
            case .server(let bytes):
                steps.removeFirst()
                return .success(bytes)
            case .client(let expected):
                wrong.append("waiting for \(expected)")
                return .failure(.timedOut)
            case nil:
                return .success([])
            }
        }
        return try result.get()
    }

    func close() async {
        lock.withLock { closed = true }
    }
}

/// 대화 fixture로 읽는 메일 클라이언트. 비밀번호는 fixture에 적힌 지어낸 값이다.
func scriptedClient(_ link: ScriptedIMAPLink) -> MailClient {
    let account = MailAccount(address: "me@example.com", password: MailPassword("fixture-pass\"word")!)!
    return MailClient(account: account, timeZone: TimeZone(identifier: "Asia/Seoul")!) { _ async throws(MailError) -> any IMAPLink in link }
}

func mailDate(_ text: String) -> Date {
    try! Date.ISO8601FormatStyle().parse(text)
}
