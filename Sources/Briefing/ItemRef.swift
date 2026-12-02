// Author: JunyoungJung · 2026-12-02
import Foundation

/// The original item a briefing entry points at. The case is the source, so a link or a
/// checkpoint is always built from a known shape, never from an address the model wrote.
///
/// Stored as one readable string: `task:801`, `comment:801:901`, `chat:123:456`,
/// `mail:10:25`, `slack:CEXAMPLE:946859400.000001`. Dooray and mail ids are ASCII digit
/// strings. They can exceed 2^53, so they are never parsed as numbers.
public enum ItemRef: Hashable, Sendable {
    case task(postID: String)
    case comment(postID: String, commentID: String)
    case chat(roomID: String, messageID: String)
    case mail(uidValidity: String, uid: String)
    case slack(channelID: String, ts: String)

    /// Parses the stored form. Anything else is nil: an unknown prefix, a missing or extra
    /// part, or an id outside its pattern.
    public init?(_ text: String) {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        switch (parts.first, parts.count) {
        case ("task", 2) where Self.isDigits(parts[1]):
            self = .task(postID: parts[1])
        case ("comment", 3) where Self.isDigits(parts[1]) && Self.isDigits(parts[2]):
            self = .comment(postID: parts[1], commentID: parts[2])
        case ("chat", 3) where Self.isDigits(parts[1]) && Self.isDigits(parts[2]):
            self = .chat(roomID: parts[1], messageID: parts[2])
        case ("mail", 3) where Self.isDigits(parts[1]) && Self.isDigits(parts[2]):
            self = .mail(uidValidity: parts[1], uid: parts[2])
        case ("slack", 3) where Self.isSlackChannel(parts[1]) && Self.isSlackTimestamp(parts[2]):
            self = .slack(channelID: parts[1], ts: parts[2])
        default:
            return nil
        }
    }

    /// The source this item came from.
    public var source: Source {
        switch self {
        case .task, .comment: .task
        case .chat: .chat
        case .mail: .mail
        case .slack: .slack
        }
    }

    private static func isDigits(_ text: String) -> Bool {
        text.wholeMatch(of: /[0-9]+/) != nil
    }

    private static func isSlackChannel(_ text: String) -> Bool {
        text.wholeMatch(of: /[A-Z0-9]+/) != nil
    }

    private static func isSlackTimestamp(_ text: String) -> Bool {
        text.wholeMatch(of: /[0-9]+\.[0-9]+/) != nil
    }
}

extension ItemRef: CustomStringConvertible {
    /// The stored form. `ItemRef(ref.description) == ref` holds for every valid value.
    public var description: String {
        switch self {
        case .task(let postID): "task:\(postID)"
        case .comment(let postID, let commentID): "comment:\(postID):\(commentID)"
        case .chat(let roomID, let messageID): "chat:\(roomID):\(messageID)"
        case .mail(let uidValidity, let uid): "mail:\(uidValidity):\(uid)"
        case .slack(let channelID, let ts): "slack:\(channelID):\(ts)"
        }
    }
}

extension ItemRef: Codable {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard let ref = ItemRef(text) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not an item reference: \(text)")
        }
        self = ref
    }

    /// Refuses a value built with an id outside its pattern, so a file never holds a
    /// reference it cannot read back.
    public func encode(to encoder: any Encoder) throws {
        guard ItemRef(description) == self else {
            throw EncodingError.invalidValue(self, .init(codingPath: encoder.codingPath, debugDescription: "Not an item reference: \(description)"))
        }
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}
