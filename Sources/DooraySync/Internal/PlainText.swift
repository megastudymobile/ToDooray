// Author: JunyoungJung · 2026-12-02
import Foundation

/// 업무 본문이나 댓글을 한 줄의 평문으로 바꾼다. 최대 `limit`자.
///
/// 태그는 공백으로 바꾸고, 흔한 문자 참조는 풀고, 이어진 공백은 모두 공백 하나로 줄인다.
/// 그 밖에 Markdown은 그대로 둔다.
func plainText(_ markup: String, limit: Int) -> String {
    let withoutTags = markup.replacing(/<[^>]+>/, with: " ")
    let decoded = withoutTags.replacing(/&(#[0-9]{1,7}|#[xX][0-9a-fA-F]{1,6}|[a-zA-Z]{2,8});/) { match in
        decodeReference(String(match.output.1)) ?? String(match.output.0)
    }
    return clipped(decoded.split(whereSeparator: \.isWhitespace).joined(separator: " "), limit: limit)
}

/// 앞의 `limit`자.
func clipped(_ text: String, limit: Int) -> String {
    text.count > limit ? String(text.prefix(limit)) : text
}

private let namedReferences: [String: String] = [
    "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ",
]

/// `amp`, `#38`, `#x26` → `&`. nil이면 참조를 적힌 그대로 둔다.
private func decodeReference(_ name: String) -> String? {
    if let named = namedReferences[name] { return named }
    guard name.hasPrefix("#") else { return nil }
    let digits = name.dropFirst()
    let value = digits.first == "x" || digits.first == "X"
        ? UInt32(digits.dropFirst(), radix: 16)
        : UInt32(digits, radix: 10)
    return value.flatMap(Unicode.Scalar.init).map { String(Character($0)) }
}
