// Author: JunyoungJung · 2026-12-02
import Foundation

/// 브리핑 항목이 가리키는 원래 항목. case가 곧 출처여서 링크나 확인 지점은 언제나 정해진
/// 모양에서 만들고, 모델이 쓴 주소로는 만들지 않는다.
///
/// 읽을 수 있는 문자열 하나로 저장한다: `task:801`, `comment:801:901`, `chat:123:456`,
/// `mail:10:25`, `slack:CEXAMPLE:946859400.000001`. Dooray와 메일 ID는 ASCII 숫자 문자열이다.
/// 2^53을 넘을 수 있으므로 숫자로 읽지 않는다.
public enum ItemRef: Hashable, Sendable {
    case task(postID: String)
    case comment(postID: String, commentID: String)
    case chat(roomID: String, messageID: String)
    case mail(uidValidity: String, uid: String)
    case slack(channelID: String, ts: String)

    /// 저장 형식을 읽는다. 모르는 접두어, 빠지거나 남는 부분, 패턴에 맞지 않는 ID처럼 그 밖의
    /// 값은 모두 nil이다.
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

    /// 이 항목이 온 출처.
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
    /// 저장 형식. 올바른 값이면 언제나 `ItemRef(ref.description) == ref`가 성립한다.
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

    /// 패턴에 맞지 않는 ID로 만든 값을 거절해, 파일에 다시 읽을 수 없는 참조가 들어가지
    /// 않게 한다.
    public func encode(to encoder: any Encoder) throws {
        guard ItemRef(description) == self else {
            throw EncodingError.invalidValue(self, .init(codingPath: encoder.codingPath, debugDescription: "Not an item reference: \(description)"))
        }
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}
