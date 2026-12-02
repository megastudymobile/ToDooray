// Author: JunyoungJung · 2026-12-02
import Foundation

/// A task body or comment as one line of plain text, at most `limit` characters.
///
/// Tags become spaces, the common character references are decoded, and every run of
/// whitespace becomes one space. Markdown passes through unchanged apart from that.
func plainText(_ markup: String, limit: Int) -> String {
    let withoutTags = markup.replacing(/<[^>]+>/, with: " ")
    let decoded = withoutTags.replacing(/&(#[0-9]{1,7}|#[xX][0-9a-fA-F]{1,6}|[a-zA-Z]{2,8});/) { match in
        decodeReference(String(match.output.1)) ?? String(match.output.0)
    }
    return clipped(decoded.split(whereSeparator: \.isWhitespace).joined(separator: " "), limit: limit)
}

/// The first `limit` characters.
func clipped(_ text: String, limit: Int) -> String {
    text.count > limit ? String(text.prefix(limit)) : text
}

private let namedReferences: [String: String] = [
    "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ",
]

/// `amp`, `#38` or `#x26` → `&`. nil leaves the reference as written.
private func decodeReference(_ name: String) -> String? {
    if let named = namedReferences[name] { return named }
    guard name.hasPrefix("#") else { return nil }
    let digits = name.dropFirst()
    let value = digits.first == "x" || digits.first == "X"
        ? UInt32(digits.dropFirst(), radix: 16)
        : UInt32(digits, radix: 10)
    return value.flatMap(Unicode.Scalar.init).map { String(Character($0)) }
}
