// Author: JunyoungJung · 2026-12-02
import Foundation

/// IMAP 서버와 바이트를 주고받는 길. 앱은 `NetworkLink`(TLS)를, 테스트는 저장한 대화를 되풀이하는
/// 가짜를 쓴다.
protocol IMAPLink: AnyObject, Sendable {
    func send(_ bytes: [UInt8]) async throws(MailError)
    /// 받은 바이트. 서버가 연결을 닫았으면 빈 배열.
    func receive() async throws(MailError) -> [UInt8]
    func close() async
}

/// `EXAMINE INBOX`의 결과.
struct SelectedMailbox: Equatable, Sendable {
    let uidValidity: UInt32
    let exists: Int
    /// 서버가 끝 응답에 `[READ-ONLY]`를 붙였는지. 붙였으면 이 연결에서는 어떤 플래그도 바뀌지 않는다.
    let readOnly: Bool
}

/// 연결 하나의 IMAP 대화. 읽기 전용 명령만 있다: LOGIN, EXAMINE, UID SEARCH, UID FETCH, LOGOUT.
/// 받은편지함은 `EXAMINE`으로만 열어 서버가 읽기 전용으로 다루고, 본문은 `BODY.PEEK`로만 받는다.
/// `STORE`, `SELECT`, `EXPUNGE`나 메일 보내기는 이 타입에 없다.
///
/// 한 작업 안에서만 쓰고 여러 작업이 나눠 쓰지 않는다.
final class IMAPSession {
    private let link: any IMAPLink
    private var framing = IMAPFraming()
    private var tagNumber = 0
    /// 보낸 명령 이름(`LOGIN`, `EXAMINE`, `UID FETCH` …). 테스트가 읽기 전용 명령만 보냈는지 본다.
    private(set) var sentCommands: [String] = []

    init(link: any IMAPLink) {
        self.link = link
    }

    /// 서버의 첫 인사. `* OK`나 `* PREAUTH`여야 한다.
    func readGreeting() async throws(MailError) {
        switch try await nextResponse() {
        case .status(.ok, _), .status(.preauth, _): return
        case .status(.bye, _): throw .refused("greeting")
        default: throw .malformed("greeting")
        }
    }

    /// 서버가 받지 않으면 `authFailed`. 비밀번호는 보낸 명령 기록과 오류에 남지 않는다.
    func login(address: String, password: MailPassword) async throws(MailError) {
        do {
            _ = try await run("LOGIN", [.text("LOGIN "), Self.astring(address), .text(" "), Self.astring(password.reveal())])
        } catch .refused {
            throw .authFailed
        }
    }

    /// 받은편지함을 읽기 전용으로 연다. UIDVALIDITY가 없으면 메일 ID를 만들 수 없어 실패한다.
    func examineInbox() async throws(MailError) -> SelectedMailbox {
        let (responses, code) = try await command("EXAMINE", [.text("EXAMINE INBOX")])
        var uidValidity: UInt32?
        var exists = 0
        for response in responses {
            switch response {
            case .status(.ok, let code?):
                let parts = code.split(separator: " ")
                if parts.count == 2, parts[0].uppercased() == "UIDVALIDITY" { uidValidity = UInt32(parts[1]) }
            case .exists(let count):
                exists = count
            default:
                break
            }
        }
        guard let uidValidity, uidValidity > 0 else { throw .malformed("UIDVALIDITY") }
        return SelectedMailbox(uidValidity: uidValidity, exists: exists, readOnly: code?.uppercased() == "READ-ONLY")
    }

    /// `UID SEARCH <criteria>`. `criteria`는 앱이 만든 글이고 사용자 입력이 들어가지 않는다.
    func uidSearch(_ criteria: String) async throws(MailError) -> [UInt32] {
        let responses = try await run("UID SEARCH", [.text("UID SEARCH \(criteria)")])
        return responses.flatMap { response -> [UInt32] in
            if case .search(let uids) = response { uids } else { [] }
        }
    }

    /// `UID FETCH <uids> <items>`. 서버가 따로 보낸 FETCH(다른 메일의 플래그 변경)는 빼고, 요청한
    /// UID의 응답만 돌려준다.
    func uidFetch(_ uids: [UInt32], items: String) async throws(MailError) -> [UInt32: [String: IMAPValue]] {
        guard !uids.isEmpty else { return [:] }
        precondition(!items.uppercased().contains("BODY[") && !items.uppercased().contains("RFC822"),
                     "본문은 BODY.PEEK로만 받는다. BODY[]와 RFC822는 읽음 표시를 남긴다.")
        let set = uids.map(String.init).joined(separator: ",")
        let responses = try await run("UID FETCH", [.text("UID FETCH \(set) \(items)")])
        let wanted = Set(uids)
        var result: [UInt32: [String: IMAPValue]] = [:]
        for case .fetch(let attributes) in responses {
            guard let uid = attributes["UID"]?.atom.flatMap(UInt32.init), wanted.contains(uid) else { continue }
            result[uid, default: [:]].merge(attributes) { _, new in new }
        }
        return result
    }

    /// 실패해도 연결은 닫는다.
    func logout() async {
        _ = try? await run("LOGOUT", [.text("LOGOUT")])
        await link.close()
    }

    // MARK: 명령

    enum Part {
        case text(String)
        /// `{n}` 뒤에 보내는 바이트. 서버의 `+`를 기다린 뒤 보낸다.
        case literal([UInt8])
    }

    /// 명령 하나를 보내고 같은 태그의 끝 응답까지 읽는다. 그 사이의 태그 없는 응답을 돌려준다.
    /// 끝 응답이 OK가 아니면 `refused(name)`.
    private func run(_ name: String, _ parts: [Part]) async throws(MailError) -> [IMAPResponse] {
        try await command(name, parts).untagged
    }

    /// `run`과 같고, 끝 응답의 `[코드]`도 돌려준다.
    private func command(_ name: String, _ parts: [Part]) async throws(MailError) -> (untagged: [IMAPResponse], code: String?) {
        tagNumber += 1
        let tag = "T\(tagNumber)"
        sentCommands.append(name)
        var untagged: [IMAPResponse] = []
        var pending = Array("\(tag) ".utf8)
        for part in parts {
            switch part {
            case .text(let text):
                pending += Array(text.utf8)
            case .literal(let bytes):
                pending += Array("{\(bytes.count)}\r\n".utf8)
                try await link.send(pending)
                pending = bytes
                // 서버가 받아도 된다고 할 때까지 기다린다. 그 전에 끝 응답이 오면 거절이다.
                waiting: while true {
                    let response = try await nextResponse()
                    switch response {
                    case .continuation: break waiting
                    case .tagged(tag, _, _): throw .refused(name)
                    case .status(.bye, _): throw .refused(name)
                    default: untagged.append(response)
                    }
                }
            }
        }
        pending += Array("\r\n".utf8)
        try await link.send(pending)

        while true {
            let response = try await nextResponse()
            switch response {
            case .tagged(tag, let status, let code):
                guard status == .ok else { throw .refused(name) }
                return (untagged, code)
            case .tagged:
                throw .malformed("unexpected tag")
            case .status(.bye, _) where name != "LOGOUT":
                throw .refused(name)
            default:
                untagged.append(response)
            }
        }
    }

    private func nextResponse() async throws(MailError) -> IMAPResponse {
        while true {
            if let bytes = try framing.next() {
                return try IMAPResponse.parse(bytes)
            }
            let received = try await link.receive()
            guard !received.isEmpty else { throw .unreachable }
            framing.append(received)
        }
    }

    /// 사용자 값(주소, 비밀번호)을 IMAP 문자열로. 출력 가능한 ASCII면 따옴표 문자열이고, 아니면
    /// 리터럴이다. 따옴표 안의 `"`와 `\`는 앞에 `\`를 붙인다.
    static func astring(_ value: String) -> Part {
        let bytes = Array(value.utf8)
        guard bytes.allSatisfy({ (0x20...0x7e).contains($0) }) else { return .literal(bytes) }
        var quoted = "\""
        for character in value {
            if character == "\"" || character == "\\" { quoted.append("\\") }
            quoted.append(character)
        }
        quoted.append("\"")
        return .text(quoted)
    }
}
