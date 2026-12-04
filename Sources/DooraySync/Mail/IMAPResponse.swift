// Author: JunyoungJung · 2026-12-02
import Foundation

// IMAP 응답 읽기(RFC 3501 9절의 응답 문법 가운데 이 앱이 쓰는 부분).
//
// 서버 응답 하나는 CRLF로 끝나는 줄이지만, 줄 끝이 `{n}`이면 그 뒤 n바이트가 리터럴이고 응답은
// 리터럴 다음에도 이어진다. 그래서 줄을 먼저 나누지 않고 `IMAPFraming`이 리터럴까지 포함한 응답
// 하나를 통째로 떼어 낸 뒤, `IMAPScanner`가 괄호·따옴표·리터럴을 값 나무(`IMAPValue`)로 읽는다.
// 제목처럼 서버가 리터럴로 보낼 수 있는 값도 따옴표 문자열과 똑같이 다룬다.

/// 응답 안의 값 하나. 숫자와 플래그(`\Seen`)는 atom이다.
indirect enum IMAPValue: Equatable, Sendable {
    case atom(String)
    /// 따옴표 문자열이나 리터럴. 바이트 그대로이고, 문자 집합 해석은 쓰는 쪽이 한다.
    case string([UInt8])
    case `nil`
    case list([IMAPValue])

    var atom: String? {
        if case .atom(let text) = self { text } else { nil }
    }

    var list: [IMAPValue]? {
        if case .list(let values) = self { values } else { nil }
    }

    /// 문자열의 바이트. NIL이면 nil.
    var bytes: [UInt8]? {
        switch self {
        case .string(let bytes): bytes
        case .atom(let text): Array(text.utf8)
        case .nil, .list: nil
        }
    }
}

enum IMAPStatus: String, Sendable {
    case ok = "OK"
    case no = "NO"
    case bad = "BAD"
    case bye = "BYE"
    case preauth = "PREAUTH"
}

/// 이 앱이 구분하는 응답. 나머지(`EXISTS`, `CAPABILITY`, `FLAGS` 등)는 `exists` 말고는 `other`다.
enum IMAPResponse: Equatable, Sendable {
    /// `+`. 서버가 리터럴을 보내도 된다고 알렸다.
    case continuation
    /// `T1 OK [코드] 글`. `code`는 대괄호 안이다(예: `AUTHENTICATIONFAILED`).
    case tagged(tag: String, status: IMAPStatus, code: String?)
    /// `* OK [UIDVALIDITY 3857529045] 글`처럼 태그 없는 상태 응답.
    case status(IMAPStatus, code: String?)
    /// `* SEARCH 1 2 3`
    case search([UInt32])
    /// `* 12 FETCH (UID 34 FLAGS (\Seen) …)`. 키는 대문자로 바꾼 항목 이름이다(`BODY[]<0>` 포함).
    case fetch([String: IMAPValue])
    /// `* 172 EXISTS`
    case exists(Int)
    case other

    /// 응답 하나의 바이트(`IMAPFraming`이 떼어 낸 것, 끝 CRLF 없음)를 읽는다.
    static func parse(_ bytes: [UInt8]) throws(MailError) -> IMAPResponse {
        var scanner = IMAPScanner(bytes)
        if scanner.peek == UInt8(ascii: "+") { return .continuation }
        let tag = scanner.word()
        guard !tag.isEmpty else { throw .malformed("empty response") }
        scanner.skipSpaces()

        guard tag == "*" else {
            guard let status = IMAPStatus(rawValue: scanner.word().uppercased()) else { throw .malformed("tagged status") }
            return .tagged(tag: tag, status: status, code: scanner.responseCode())
        }

        let first = scanner.word()
        if let status = IMAPStatus(rawValue: first.uppercased()) {
            return .status(status, code: scanner.responseCode())
        }
        if first.uppercased() == "SEARCH" {
            var numbers: [UInt32] = []
            while true {
                scanner.skipSpaces()
                let word = scanner.word()
                if word.isEmpty { break }
                guard let number = UInt32(word) else { throw .malformed("search result") }
                numbers.append(number)
            }
            return .search(numbers)
        }
        guard let number = Int(first) else { return .other }
        scanner.skipSpaces()
        switch scanner.word().uppercased() {
        case "EXISTS":
            return .exists(number)
        case "FETCH":
            scanner.skipSpaces()
            guard case .list(let items) = try scanner.value() else { throw .malformed("fetch list") }
            return .fetch(try fetchAttributes(items))
        default:
            return .other
        }
    }

    /// `(UID 34 FLAGS (\Seen))` → `["UID": 34, "FLAGS": [\Seen]]`. 이름과 값이 번갈아 온다.
    private static func fetchAttributes(_ items: [IMAPValue]) throws(MailError) -> [String: IMAPValue] {
        guard items.count.isMultiple(of: 2) else { throw .malformed("fetch pairs") }
        var attributes: [String: IMAPValue] = [:]
        for index in stride(from: 0, to: items.count, by: 2) {
            guard let name = items[index].atom else { throw .malformed("fetch item name") }
            attributes[name.uppercased()] = items[index + 1]
        }
        return attributes
    }
}

/// 받은 바이트를 응답 단위로 떼어 낸다. 줄 끝의 `{n}`(또는 `{n+}`)을 만나면 n바이트를 더 붙이고
/// 다음 줄로 이어 간다.
struct IMAPFraming {
    /// 응답 하나의 최대 크기. 본문은 `MailClient.bodyByteLimit`씩만 받으므로 넉넉하다.
    static let maxResponseBytes = 4 * 1024 * 1024

    private var buffer: [UInt8] = []

    mutating func append(_ bytes: [UInt8]) {
        buffer.append(contentsOf: bytes)
    }

    /// 완성된 응답이 있으면 떼어 내 돌려준다. 아직 덜 받았으면 nil.
    mutating func next() throws(MailError) -> [UInt8]? {
        var cursor = 0
        while true {
            guard let newline = buffer[cursor...].firstIndex(of: UInt8(ascii: "\n")) else {
                if buffer.count > Self.maxResponseBytes { throw .malformed("response too large") }
                return nil
            }
            let lineEnd = newline > cursor && buffer[newline - 1] == UInt8(ascii: "\r") ? newline - 1 : newline
            if let length = Self.literalLength(buffer[cursor..<lineEnd]) {
                guard length <= Self.maxResponseBytes else { throw .malformed("literal too large") }
                let literalEnd = newline + 1 + length
                guard buffer.count >= literalEnd else { return nil }
                cursor = literalEnd
                continue
            }
            let response = Array(buffer[..<lineEnd])
            buffer.removeSubrange(...newline)
            return response
        }
    }

    /// 줄이 `{123}`이나 `{123+}`로 끝나면 123.
    static func literalLength(_ line: ArraySlice<UInt8>) -> Int? {
        guard line.last == UInt8(ascii: "}"), let open = line.lastIndex(of: UInt8(ascii: "{")) else { return nil }
        var digits = line[(open + 1)..<(line.endIndex - 1)]
        if digits.last == UInt8(ascii: "+") { digits = digits.dropLast() }
        guard !digits.isEmpty, digits.count <= 9, digits.allSatisfy({ (0x30...0x39).contains($0) }) else { return nil }
        return Int(String(decoding: digits, as: UTF8.self))
    }
}

/// 응답 바이트를 앞에서부터 읽는다.
struct IMAPScanner {
    private let bytes: [UInt8]
    private var index = 0

    init(_ bytes: [UInt8]) {
        self.bytes = bytes
    }

    var peek: UInt8? { index < bytes.count ? bytes[index] : nil }

    mutating func skipSpaces() {
        while peek == UInt8(ascii: " ") { index += 1 }
    }

    /// 공백이나 괄호 앞까지의 낱말. 대괄호 안(`BODY[HEADER.FIELDS (SUBJECT)]`)과 그 뒤의 `<0>`은
    /// 공백과 괄호가 있어도 한 낱말이다.
    mutating func word() -> String {
        let start = index
        var depth = 0
        while let byte = peek {
            if byte == UInt8(ascii: "[") {
                depth += 1
            } else if byte == UInt8(ascii: "]") {
                depth = max(0, depth - 1)
            } else if depth == 0, [UInt8(ascii: " "), UInt8(ascii: "("), UInt8(ascii: ")"), 0x0d, 0x0a].contains(byte) {
                break
            }
            index += 1
        }
        return String(decoding: bytes[start..<index], as: UTF8.self)
    }

    /// 상태 응답의 `[코드 인자]`. 없으면 nil.
    mutating func responseCode() -> String? {
        skipSpaces()
        guard peek == UInt8(ascii: "["), let close = bytes[index...].firstIndex(of: UInt8(ascii: "]")) else { return nil }
        let code = String(decoding: bytes[(index + 1)..<close], as: UTF8.self)
        index = close + 1
        return code
    }

    /// 값 하나: 괄호 목록, 따옴표 문자열, 리터럴, NIL, atom.
    mutating func value() throws(MailError) -> IMAPValue {
        skipSpaces()
        guard let byte = peek else { throw .malformed("missing value") }
        switch byte {
        case UInt8(ascii: "("):
            index += 1
            var values: [IMAPValue] = []
            while true {
                skipSpaces()
                guard let next = peek else { throw .malformed("unclosed list") }
                if next == UInt8(ascii: ")") {
                    index += 1
                    return .list(values)
                }
                values.append(try value())
            }
        case UInt8(ascii: "\""):
            index += 1
            var text: [UInt8] = []
            while let next = peek {
                index += 1
                if next == UInt8(ascii: "\"") { return .string(text) }
                if next == UInt8(ascii: "\\"), let escaped = peek {
                    index += 1
                    text.append(escaped)
                } else {
                    text.append(next)
                }
            }
            throw .malformed("unclosed quoted string")
        case UInt8(ascii: "{"):
            guard let close = bytes[index...].firstIndex(of: UInt8(ascii: "}")),
                  let length = IMAPFraming.literalLength(bytes[index...close]) else { throw .malformed("literal length") }
            index = close + 1
            if peek == 0x0d { index += 1 }
            guard peek == 0x0a else { throw .malformed("literal line end") }
            index += 1
            guard index + length <= bytes.count else { throw .malformed("short literal") }
            let text = Array(bytes[index..<(index + length)])
            index += length
            return .string(text)
        default:
            let word = word()
            guard !word.isEmpty else { throw .malformed("unexpected byte \(byte)") }
            return word.uppercased() == "NIL" ? .nil : .atom(word)
        }
    }
}
