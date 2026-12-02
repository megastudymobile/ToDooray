// Author: JunyoungJung · 2026-12-02
import Foundation

/// 메일 원문(RFC 5322 + MIME)에서 AI에게 넘길 글을 꺼낸다.
///
/// - 본문: 첨부가 아닌 `text/plain` 파트를 모두 이어 붙인다. 없으면 `text/html` 파트에서 화면에
///   보이는 글자만 남긴다(`visibleText`). 기존 브리핑의 `collect_dooray.py get`과 같은 순서다.
/// - 전송 인코딩: base64, quoted-printable, 7bit/8bit.
/// - 문자 집합: UTF-8, EUC-KR(CP949로 읽음), 그 밖에 시스템이 아는 IANA 이름. 표시가 없으면
///   UTF-8, CP949, ISO-8859-1 순서로 맞는 것을 쓴다.
/// - 머리글: RFC 2047 인코딩 낱말(`=?euc-kr?B?…?=`). 이어진 낱말은 바이트를 합친 뒤 한 번에 풀어,
///   한 글자가 두 낱말에 걸쳐 나뉜 경우도 읽는다.
enum MIMEText {
    /// 원문에서 본문을 꺼낸다. `rawTruncated`는 원문을 크기 한도까지만 받았다는 뜻이다.
    static func body(uid: String, raw: [UInt8], rawTruncated: Bool, limit: Int = MailBody.characterLimit) -> MailBody {
        var parts = Parts()
        collect(Entity(raw), depth: 0, into: &parts)
        let fromHTML = parts.plain.isEmpty && !parts.html.isEmpty
        let texts = fromHTML ? parts.html.map(visibleText) : parts.plain.map(plainText)
        let joined = texts.filter { !$0.isEmpty }.joined(separator: "\n")
        return MailBody(
            uid: uid,
            text: joined.count > limit ? String(joined.prefix(limit)) : joined,
            fromHTML: fromHTML,
            truncated: joined.count > limit || rawTruncated || parts.skipped
        )
    }

    /// 머리글 값 하나(제목, 보낸 사람 이름)를 글로. 인코딩 낱말을 풀고, 인코딩 없이 8비트로 온 값은
    /// 문자 집합을 짐작해 읽는다.
    static func header(_ bytes: [UInt8]) -> String {
        decodeWords(decode(bytes, charset: nil))
    }

    // MARK: 파트

    private struct Parts {
        var plain: [String] = []
        var html: [String] = []
        /// 깊이나 개수 한도로 읽지 않은 파트가 있다.
        var skipped = false
        var visited = 0
    }

    /// 파트 수와 중첩 깊이 한도. 기존 CLI(`DoorayMailClient`)와 같다.
    private static let maxParts = 100
    private static let maxDepth = 10

    private static func collect(_ entity: Entity, depth: Int, into parts: inout Parts) {
        if entity.isAttachment { return }
        parts.visited += 1
        guard parts.visited <= maxParts, depth <= maxDepth else {
            parts.skipped = true
            return
        }
        let type = entity.contentType
        if type.value.hasPrefix("multipart/") {
            guard let boundary = type.parameters["boundary"], !boundary.isEmpty else { return }
            for child in entity.children(boundary: boundary) {
                collect(child, depth: depth + 1, into: &parts)
            }
        } else if type.value == "text/plain" || type.value == "text/html" {
            let text = decode(entity.decodedBody(), charset: type.parameters["charset"])
            if type.value == "text/plain" { parts.plain.append(text) } else { parts.html.append(text) }
        }
    }

    /// 일반 텍스트 본문. 줄바꿈을 LF로 맞추고 줄 끝 공백과 앞뒤 빈 줄을 지운다.
    private static func plainText(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.replacing(/[ \t]+$/, with: "") }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: HTML

    /// 화면에 보이는 글자만. 태그와 속성(링크 주소 포함), 주석, `script`·`style`·`head` 안은 버린다.
    /// 문단을 나누는 태그는 줄바꿈으로, 나머지 태그는 아무것도 아닌 것으로 바꾼다. 문자 참조를 풀고
    /// 이어진 공백을 하나로, 빈 줄을 없앤다.
    static func visibleText(_ html: String) -> String {
        var output = ""
        var text = ""
        let scalars = Array(html.unicodeScalars)
        var index = 0

        func flush() {
            output += decodeEntities(text)
            text = ""
        }

        while index < scalars.count {
            let scalar = scalars[index]
            guard scalar == "<" else {
                // HTML 원문의 줄바꿈은 공백이다. 줄은 문단 태그로만 나눈다.
                text.unicodeScalars.append(scalar == "\n" || scalar == "\r" ? " " : scalar)
                index += 1
                continue
            }
            flush()
            if matches(scalars, at: index, "<!--") {
                index = find(scalars, "-->", from: index + 4).map { $0 + 3 } ?? scalars.count
                continue
            }
            let (name, closing, end) = tag(scalars, at: index)
            index = end
            if !closing, hiddenTags.contains(name) {
                index = findClosing(scalars, name: name, from: index) ?? scalars.count
                continue
            }
            if blockTags.contains(name) {
                output += "\n"
            } else if cellTags.contains(name) {
                output += " "
            }
        }
        flush()

        return output
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .split(separator: "\n")
            .map { $0.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\r" || $0 == "\u{0C}" }).joined(separator: " ") }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    /// 표의 칸은 공백으로 나눈다.
    private static let cellTags: Set<String> = ["td", "th"]
    private static let hiddenTags: Set<String> = ["script", "style", "head", "title", "template"]
    private static let blockTags: Set<String> = [
        "p", "div", "br", "tr", "li", "ul", "ol", "table", "thead", "tbody", "h1", "h2", "h3", "h4", "h5", "h6",
        "blockquote", "hr", "section", "article", "header", "footer", "pre", "dd", "dt", "dl",
    ]

    /// `<` 위치의 태그 이름(소문자), 닫는 태그인지, 태그가 끝난 다음 위치. 속성 값의 따옴표 안에 있는
    /// `>`는 태그 끝이 아니다.
    private static func tag(_ scalars: [Unicode.Scalar], at start: Int) -> (String, Bool, Int) {
        var index = start + 1
        let closing = index < scalars.count && scalars[index] == "/"
        if closing { index += 1 }
        var name = ""
        while index < scalars.count, scalars[index].properties.isAlphabetic || ("0"..."9").contains(scalars[index]) {
            name.unicodeScalars.append(scalars[index])
            index += 1
        }
        var quote: Unicode.Scalar?
        while index < scalars.count {
            let scalar = scalars[index]
            index += 1
            if let open = quote {
                if scalar == open { quote = nil }
            } else if scalar == "\"" || scalar == "'" {
                quote = scalar
            } else if scalar == ">" {
                break
            }
        }
        return (name.lowercased(), closing, index)
    }

    /// `</name ...>` 다음 위치.
    private static func findClosing(_ scalars: [Unicode.Scalar], name: String, from start: Int) -> Int? {
        var index = start
        while let open = find(scalars, "</", from: index) {
            let (found, _, end) = tag(scalars, at: open)
            if found == name { return end }
            index = open + 2
        }
        return nil
    }

    private static func matches(_ scalars: [Unicode.Scalar], at index: Int, _ text: String) -> Bool {
        let wanted = Array(text.unicodeScalars)
        guard index + wanted.count <= scalars.count else { return false }
        for offset in wanted.indices where String(scalars[index + offset]).lowercased() != String(wanted[offset]) {
            return false
        }
        return true
    }

    private static func find(_ scalars: [Unicode.Scalar], _ text: String, from start: Int) -> Int? {
        var index = start
        while index < scalars.count {
            if matches(scalars, at: index, text) { return index }
            index += 1
        }
        return nil
    }

    private static let namedEntities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}",
        "middot": "·", "hellip": "…", "ndash": "–", "mdash": "—", "lsquo": "‘", "rsquo": "’",
        "ldquo": "“", "rdquo": "”", "bull": "•", "copy": "©", "reg": "®", "trade": "™",
        "larr": "←", "rarr": "→", "uarr": "↑", "darr": "↓", "times": "×", "divide": "÷",
        "laquo": "«", "raquo": "»",
    ]

    /// `&amp;`, `&#38;`, `&#x26;` → `&`. 모르는 이름은 적힌 그대로 둔다.
    private static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        return text.replacing(/&(#[0-9]{1,7}|#[xX][0-9a-fA-F]{1,6}|[a-zA-Z]{2,8});/) { match in
            let name = String(match.output.1)
            if let named = namedEntities[name] { return named }
            return decodeReference(name) ?? String(match.output.0)
        }
    }

    // MARK: 문자 집합

    /// `charset`으로 바이트를 글로. 이름이 없거나 모르면 UTF-8, CP949 순서로 맞는 것을 쓰고, 둘 다
    /// 아니면 UTF-8로 읽되 틀린 바이트는 대체 문자로 바꾼다. 크기 한도로 잘려 끝 글자가 덜 왔으면 그
    /// 글자만 빼고 읽는다.
    static func decode(_ bytes: [UInt8], charset: String?) -> String {
        if let encoding = charset.flatMap(encoding(named:)) {
            if encoding == .utf8 { return String(decoding: bytes, as: UTF8.self) }
            if let text = strict(bytes, encoding, tail: 1) { return text }
            // 표시와 다른 바이트가 섞였으면 아래 짐작으로 넘어간다.
        }
        if let text = strict(bytes, .utf8, tail: 3) { return text }
        if let text = strict(bytes, koreanEncoding, tail: 1) { return text }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// 엄격하게 읽는다. 맞지 않으면 끝의 `tail`바이트까지 하나씩 빼며 다시 본다(덜 온 끝 글자).
    private static func strict(_ bytes: [UInt8], _ encoding: String.Encoding, tail: Int) -> String? {
        for dropped in 0...min(tail, bytes.count) {
            if let text = String(data: Data(bytes.dropLast(dropped)), encoding: encoding) { return text }
        }
        return nil
    }

    /// EUC-KR와 그 별명은 EUC-KR을 포함하는 CP949로 읽는다. 한국 메일 프로그램이 EUC-KR이라고 적고
    /// 확장 완성형 글자를 넣는 일이 흔하기 때문이다.
    private static let koreanEncoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
        CFStringEncoding(CFStringEncodings.dosKorean.rawValue)
    ))

    private static let koreanNames: Set<String> = [
        "euc-kr", "euckr", "ks_c_5601-1987", "ks_c_5601", "ksc5601", "ks_c_5601-1989", "cp949", "windows-949", "x-windows-949", "ms949", "uhc",
    ]

    private static func encoding(named raw: String) -> String.Encoding? {
        let name = raw.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"")).lowercased()
        if name == "utf-8" || name == "utf8" { return .utf8 }
        if name == "us-ascii" || name == "ascii" { return .utf8 }
        if koreanNames.contains(name) { return koreanEncoding }
        let cfEncoding = CFStringConvertIANACharSetNameToEncoding(name as CFString)
        guard cfEncoding != kCFStringEncodingInvalidId else { return nil }
        return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cfEncoding))
    }

    // MARK: RFC 2047

    /// `=?charset?B|Q?글?=`을 푼다. 공백만 사이에 둔 이어진 낱말은 공백을 지우고, 같은 문자 집합이면
    /// 바이트를 합쳐 한 번에 푼다.
    static func decodeWords(_ text: String) -> String {
        guard text.contains("=?") else { return text }
        let pattern = /=\?([^?\s]+)\?([BbQq])\?([^?\s]*)\?=/
        var output = ""
        var pending: (charset: String, bytes: [UInt8])?
        var cursor = text.startIndex

        func flushPending() {
            if let current = pending { output += decode(current.bytes, charset: current.charset) }
            pending = nil
        }

        for match in text.matches(of: pattern) {
            let between = text[cursor..<match.range.lowerBound]
            // 낱말 사이가 공백뿐이면 지운다(RFC 2047 6.2). 아니면 사이의 글을 그대로 둔다.
            if pending == nil || !between.allSatisfy(\.isWhitespace) {
                flushPending()
                output += between
            }
            // `charset*언어` 꼴의 언어 표시는 뺀다(RFC 2231).
            let charset = String(match.output.1.split(separator: "*").first ?? match.output.1)
            let bytes = match.output.2.uppercased() == "B"
                ? base64(Array(match.output.3.utf8))
                : quotedPrintable(Array(match.output.3.utf8), underscoreIsSpace: true)
            if let current = pending, current.charset.lowercased() == charset.lowercased() {
                pending = (current.charset, current.bytes + bytes)
            } else {
                flushPending()
                pending = (charset, bytes)
            }
            cursor = match.range.upperBound
        }
        flushPending()
        output += text[cursor...]
        return output
    }

    // MARK: 전송 인코딩

    /// base64. 줄바꿈과 알파벳 밖의 글자는 건너뛰고, 크기 한도로 잘린 끝의 덜 찬 묶음은 버린다.
    static func base64(_ bytes: [UInt8]) -> [UInt8] {
        var clean = bytes.filter { byte in
            (0x41...0x5a).contains(byte) || (0x61...0x7a).contains(byte) || (0x30...0x39).contains(byte)
                || byte == UInt8(ascii: "+") || byte == UInt8(ascii: "/")
        }
        clean.removeLast(clean.count % 4 == 1 ? 1 : 0)
        let padding = (4 - clean.count % 4) % 4
        clean += Array(repeating: UInt8(ascii: "="), count: padding)
        return Data(base64Encoded: Data(clean)).map { [UInt8]($0) } ?? []
    }

    /// quoted-printable. `=XX`는 바이트로, 줄 끝의 `=`는 이어 쓰기로 본다. 머리글의 Q 인코딩에서는
    /// `_`가 공백이다.
    static func quotedPrintable(_ bytes: [UInt8], underscoreIsSpace: Bool = false) -> [UInt8] {
        var output: [UInt8] = []
        output.reserveCapacity(bytes.count)
        var index = 0
        while index < bytes.count {
            let byte = bytes[index]
            if byte == UInt8(ascii: "=") {
                if index + 1 < bytes.count, bytes[index + 1] == 0x0a {
                    index += 2
                    continue
                }
                if index + 2 < bytes.count, bytes[index + 1] == 0x0d, bytes[index + 2] == 0x0a {
                    index += 3
                    continue
                }
                if index + 2 < bytes.count, let value = UInt8(String(decoding: bytes[(index + 1)...(index + 2)], as: UTF8.self), radix: 16) {
                    output.append(value)
                    index += 3
                    continue
                }
            }
            output.append(underscoreIsSpace && byte == UInt8(ascii: "_") ? 0x20 : byte)
            index += 1
        }
        return output
    }
}

// MARK: - MIME 개체

/// 머리글과 본문으로 나눈 MIME 개체 하나(메일 전체나 multipart의 한 파트).
struct Entity {
    /// 이름은 소문자. 여러 줄로 접힌 값은 한 줄로 편다.
    let headers: [String: String]
    let body: ArraySlice<UInt8>

    init(_ bytes: [UInt8]) {
        self.init(bytes[...])
    }

    init(_ bytes: ArraySlice<UInt8>) {
        let (headerEnd, bodyStart) = Self.headerBoundary(bytes)
        headers = Self.parseHeaders(bytes[bytes.startIndex..<headerEnd])
        body = bytes[bodyStart...]
    }

    /// 값과 매개변수. 이름과 값은 소문자, 매개변수 값은 따옴표를 벗긴 그대로.
    struct HeaderValue {
        let value: String
        let parameters: [String: String]
    }

    /// 없으면 `text/plain`(RFC 2045 5.2).
    var contentType: HeaderValue {
        headers["content-type"].map(Self.parseValue) ?? HeaderValue(value: "text/plain", parameters: [:])
    }

    /// `Content-Disposition: attachment`이거나 파일 이름이 있으면 첨부다. 기존 CLI와 같은 기준이다.
    var isAttachment: Bool {
        let disposition = headers["content-disposition"].map(Self.parseValue)
        if disposition?.value == "attachment" { return true }
        let named = { (parameters: [String: String]) in parameters.keys.contains { $0 == "filename" || $0.hasPrefix("filename*") || $0 == "name" || $0.hasPrefix("name*") } }
        return named(disposition?.parameters ?? [:]) || named(contentType.parameters)
    }

    /// 전송 인코딩을 푼 본문 바이트.
    func decodedBody() -> [UInt8] {
        switch headers["content-transfer-encoding"]?.trimmingCharacters(in: .whitespaces).lowercased() {
        case "base64": MIMEText.base64(Array(body))
        case "quoted-printable": MIMEText.quotedPrintable(Array(body))
        default: Array(body)
        }
    }

    /// multipart 본문을 `--boundary` 줄로 나눈 파트들. 맺는 줄(`--boundary--`)이 없으면(크기 한도로
    /// 잘렸으면) 마지막 파트는 받은 데까지다.
    func children(boundary: String) -> [Entity] {
        let delimiter = Array("--\(boundary)".utf8)
        var parts: [Entity] = []
        var partStart: Int?
        var lineStart = body.startIndex
        while lineStart < body.endIndex {
            let newline = body[lineStart...].firstIndex(of: 0x0a)
            let lineEnd = newline ?? body.endIndex
            let next = newline.map { $0 + 1 } ?? body.endIndex
            var line = body[lineStart..<lineEnd]
            while let last = line.last, last == 0x0d || last == 0x20 || last == 0x09 { line = line.dropLast() }
            if line.starts(with: delimiter) {
                let rest = line.dropFirst(delimiter.count)
                if rest.isEmpty || Array(rest) == Array("--".utf8) {
                    if let start = partStart {
                        // 구분 줄 앞의 CRLF는 구분 줄에 딸린 것이다.
                        var end = lineStart
                        if end > start, body[end - 1] == 0x0a { end -= 1 }
                        if end > start, body[end - 1] == 0x0d { end -= 1 }
                        parts.append(Entity(body[start..<end]))
                    }
                    if !rest.isEmpty { return parts }
                    partStart = next
                }
            }
            lineStart = next
        }
        if let start = partStart, start < body.endIndex {
            parts.append(Entity(body[start..<body.endIndex]))
        }
        return parts
    }

    /// 머리글이 끝나는 곳과 본문이 시작하는 곳. 빈 줄(CRLF CRLF 또는 LF LF)이 경계다. 빈 줄이 없으면
    /// 모두 머리글이다.
    private static func headerBoundary(_ bytes: ArraySlice<UInt8>) -> (Int, Int) {
        var index = bytes.startIndex
        // 첫 줄이 빈 줄이면 머리글이 없다.
        if bytes.starts(with: [0x0d, 0x0a]) { return (index, index + 2) }
        if bytes.first == 0x0a { return (index, index + 1) }
        while let newline = bytes[index...].firstIndex(of: 0x0a) {
            let after = newline + 1
            if after < bytes.endIndex, bytes[after] == 0x0a { return (newline + 1, after + 1) }
            if after + 1 < bytes.endIndex, bytes[after] == 0x0d, bytes[after + 1] == 0x0a { return (newline + 1, after + 2) }
            index = after
        }
        return (bytes.endIndex, bytes.endIndex)
    }

    private static func parseHeaders(_ bytes: ArraySlice<UInt8>) -> [String: String] {
        // Swift 문자열에서 CRLF는 한 글자라서 LF로 나누기 전에 바꿔 둔다.
        let text = MIMEText.decode(Array(bytes), charset: nil).replacingOccurrences(of: "\r\n", with: "\n")
        var headers: [String: String] = [:]
        var currentName: String?
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if let first = line.first, first == " " || first == "\t" {
                if let name = currentName { headers[name, default: ""] += " " + line.trimmingCharacters(in: .whitespaces) }
                continue
            }
            guard let colon = line.firstIndex(of: ":") else {
                currentName = nil
                continue
            }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            // 같은 머리글이 둘이면 처음 것을 쓴다.
            if headers[name] == nil {
                headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                currentName = name
            } else {
                currentName = nil
            }
        }
        return headers
    }

    /// `text/plain; charset="euc-kr"; format=flowed` → `text/plain`, `[charset: euc-kr, format: flowed]`.
    static func parseValue(_ raw: String) -> HeaderValue {
        var pieces: [String] = []
        var current = ""
        var quoted = false
        var escaped = false
        for character in raw {
            if escaped {
                current.append(character)
                escaped = false
            } else if quoted, character == "\\" {
                escaped = true
            } else if character == "\"" {
                quoted.toggle()
            } else if character == ";", !quoted {
                pieces.append(current)
                current = ""
            } else {
                current.append(character)
            }
        }
        pieces.append(current)
        let value = pieces.first.map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? ""
        var parameters: [String: String] = [:]
        for piece in pieces.dropFirst() {
            guard let equals = piece.firstIndex(of: "=") else { continue }
            let name = piece[..<equals].trimmingCharacters(in: .whitespaces).lowercased()
            parameters[name] = piece[piece.index(after: equals)...].trimmingCharacters(in: .whitespaces)
        }
        return HeaderValue(value: value, parameters: parameters)
    }
}
