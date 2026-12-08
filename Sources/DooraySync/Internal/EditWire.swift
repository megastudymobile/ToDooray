// Author: JunyoungJung · 2026-12-08
import Foundation

/// 받은 JSON을 모양 그대로 다시 보내기 위한 값. 업무 수정이 담당자·참조자 항목을 잃지 않게 쓴다.
enum JSONValue: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    /// 큰 수도 자릿수를 잃지 않게 `Decimal`로 둔다.
    case number(Decimal)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Decimal.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: JSONValue].self))
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }
}

/// `GET /project/v1/projects/{id}/posts/{postId}`에서 업무 수정에 다시 보낼 필드만 읽는다.
struct EditablePostDTO: Sendable {
    let subject: String
    let body: Body
    /// Dooray의 조건부 갱신 값. 그대로 돌려보내면 그사이 다른 수정이 있을 때 서버가 거절한다.
    let version: Int?
    let startedAt: String?
    let dueDate: String?
    let dueDateFlag: Bool?
    let milestoneID: String?
    let tagIDs: [String]
    let priority: String?
    let estimatedDays: Int?
    let updatedAt: String
    let to: [JSONValue]
    let cc: [JSONValue]

    struct Body: Codable, Equatable, Sendable {
        let mimeType: String
        let content: String
    }
}

extension EditablePostDTO: Decodable {
    private enum CodingKeys: String, CodingKey {
        case subject, body, version, startedAt, dueDate, dueDateFlag, milestone, tags, priority, estimatedDays, updatedAt, users
    }

    private struct IDOnly: Decodable {
        let id: String
    }

    private struct Users: Decodable {
        let to: [JSONValue]?
        let cc: [JSONValue]?
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        subject = try container.decode(String.self, forKey: .subject)
        body = try container.decode(Body.self, forKey: .body)
        version = try container.decodeIfPresent(Int.self, forKey: .version)
        startedAt = try container.decodeIfPresent(String.self, forKey: .startedAt)
        dueDate = try container.decodeIfPresent(String.self, forKey: .dueDate)
        dueDateFlag = try container.decodeIfPresent(Bool.self, forKey: .dueDateFlag)
        milestoneID = try container.decodeIfPresent(IDOnly.self, forKey: .milestone)?.id
        tagIDs = try container.decodeIfPresent([IDOnly].self, forKey: .tags)?.map(\.id) ?? []
        priority = try container.decodeIfPresent(String.self, forKey: .priority)
        estimatedDays = try container.decodeIfPresent(Int.self, forKey: .estimatedDays)
        updatedAt = try container.decode(String.self, forKey: .updatedAt)
        let users = try container.decode(Users.self, forKey: .users)
        to = users.to ?? []
        cc = users.cc ?? []
    }
}

/// `PUT /project/v1/projects/{id}/posts/{postId}`의 본문. 이 API는 업무 전체를 바꾸므로 마감 말고는
/// 방금 읽은 값을 그대로 채운다. Dooray CLI(`UpdateProjectPostTool.kt`)처럼 값이 없는 키는 보내지 않는다.
/// 마감만은 없앨 때 `null`로 적는다.
struct UpdatePostRequest: Encodable, Sendable {
    let to: [JSONValue]
    let cc: [JSONValue]
    let subject: String
    let body: EditablePostDTO.Body
    let version: Int?
    let startedAt: String?
    let dueDate: String?
    let dueDateFlag: Bool
    let milestoneID: String?
    let tagIDs: [String]
    let priority: String
    let estimatedDays: Int?

    /// `post`를 그대로 두고 마감만 `dueDate`로 바꾼다. 마감이 없으면 `dueDateFlag`도 끈다.
    init(keeping post: EditablePostDTO, dueDate: String?) throws(DoorayError) {
        to = try post.to.map(Self.preservedUser)
        cc = try post.cc.map(Self.preservedUser)
        subject = post.subject
        body = post.body
        version = post.version
        startedAt = post.startedAt
        self.dueDate = dueDate
        dueDateFlag = dueDate != nil
        milestoneID = post.milestoneID
        tagIDs = post.tagIDs
        priority = post.priority ?? "none"
        estimatedDays = post.estimatedDays
    }

    private enum CodingKeys: String, CodingKey {
        case users, subject, body, version, startedAt, dueDate, dueDateFlag, milestoneId, tagIds, priority, estimatedDays
    }

    private enum UserKeys: String, CodingKey { case to, cc }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        var users = container.nestedContainer(keyedBy: UserKeys.self, forKey: .users)
        try users.encode(to, forKey: .to)
        try users.encode(cc, forKey: .cc)
        try container.encode(subject, forKey: .subject)
        try container.encode(body, forKey: .body)
        try container.encodeIfPresent(version, forKey: .version)
        try container.encodeIfPresent(startedAt, forKey: .startedAt)
        // 마감을 없애는 요청이므로 nil이어도 키를 빼지 않고 null을 적는다.
        try container.encode(dueDate, forKey: .dueDate)
        try container.encode(dueDateFlag, forKey: .dueDateFlag)
        try container.encodeIfPresent(milestoneID, forKey: .milestoneId)
        try container.encode(tagIDs, forKey: .tagIds)
        try container.encode(priority, forKey: .priority)
        try container.encodeIfPresent(estimatedDays, forKey: .estimatedDays)
    }

    /// 담당자·참조자 항목 하나를 그 사람이나 그룹을 가리키는 값만으로 다시 적는다. 받은 객체를 그대로
    /// 돌려보내지 않는다: 그룹의 구성원 목록(`members`)이나 사람마다 다른 상태(`workflow`)는 수정 요청의
    /// 값이 아니다. 가리키는 값이 없으면 그 사람을 잃을 수 있으므로 수정을 멈춘다.
    private static func preservedUser(_ entry: JSONValue) throws(DoorayError) -> JSONValue {
        guard case .object(let fields) = entry,
              case .string(let type)? = fields["type"],
              let keys = identifyingKeys[type],
              case .object(let value)? = fields[type]
        else { throw .invalidResponse("users") }
        var kept: [String: JSONValue] = [:]
        for key in keys {
            guard case .string(let text)? = value[key], !text.isEmpty else { throw .invalidResponse("users") }
            kept[key] = .string(text)
        }
        // 외부 메일 사용자의 이름은 있으면 함께 보낸다.
        if type == "emailUser", case .string(let name)? = value["name"] {
            kept["name"] = .string(name)
        }
        return .object(["type": .string(type), type: .object(kept)])
    }

    /// 종류마다 그 대상을 가리키는 키.
    private static let identifyingKeys = [
        "member": ["organizationMemberId"],
        "group": ["projectMemberGroupId"],
        "emailUser": ["emailAddress"],
    ]
}

/// `POST /project/v1/projects/{id}/posts/{postId}/logs`의 본문.
struct NewCommentRequest: Encodable, Sendable {
    let body: EditablePostDTO.Body

    init(markdown: String) {
        body = EditablePostDTO.Body(mimeType: "text/x-markdown", content: markdown)
    }
}

/// 쓰기 응답의 `result`. 모양을 보지 않는다.
struct IgnoredResult: Decodable, Sendable {
    init(from decoder: any Decoder) throws {}
}
