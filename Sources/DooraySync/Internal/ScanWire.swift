// Author: JunyoungJung · 2026-12-02
import Foundation

// 브리핑 수집만 읽는 응답 모양. 수집에 없어도 되는 필드는 `try?`로 너그럽게 읽어서,
// 이상한 방, 메시지, 댓글 하나 때문에 호출 전체가 실패하지 않고 그것만 건너뛰게 한다.

/// `{ "organizationMemberId": "…", "name": "…" }`. `name`은 자주 없거나 null이다.
struct PersonDTO: Decodable, Sendable {
    let organizationMemberId: MemberID?
    let name: String?

    private enum CodingKeys: String, CodingKey { case organizationMemberId, name }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        organizationMemberId = try? container.decodeIfPresent(MemberID.self, forKey: .organizationMemberId)
        name = try? container.decodeIfPresent(String.self, forKey: .name)
    }
}

/// `{ "type": "member", "member": { "organizationMemberId": … } }`. 방의 `me`,
/// 메시지의 `sender`, 댓글의 `creator`가 이 모양이다.
struct MemberRefDTO: Decodable, Sendable {
    let type: String?
    let member: PersonDTO?

    private enum CodingKeys: String, CodingKey { case type, member }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        type = try? container.decodeIfPresent(String.self, forKey: .type)
        member = try? container.decodeIfPresent(PersonDTO.self, forKey: .member)
    }
}

// MARK: - 메신저

/// 보관됨, 숨김, 비정상 방을 뺀 뒤 남은 읽을 만한 방.
struct Room: Sendable {
    let id: String
    let kind: ChatMessage.RoomKind
    let title: String
    let updatedAt: Date?
    /// 이 방에서 내 멤버 ID. 방이 알려 주지 않으면 nil이고, 그 방은 나를 확인하지 못한
    /// 방으로 센다.
    let me: MemberID?
}

/// `GET /messenger/v1/channels`의 항목 하나.
struct ChannelDTO: Sendable {
    let room: Room?
}

extension ChannelDTO: Decodable {
    private enum CodingKeys: String, CodingKey { case id, type, title, status, displayed, archivedAt, updatedAt, me }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let status = (try? container.decodeIfPresent(String.self, forKey: .status)) ?? "normal"
        let displayed = try? container.decodeIfPresent(Bool.self, forKey: .displayed)
        // `archivedAt`이 있고 null이 아니며 비어 있지 않으면 보관된 방이다.
        let archivedIsNull = (try? container.decodeNil(forKey: .archivedAt)) ?? true
        let archivedText = try? container.decodeIfPresent(String.self, forKey: .archivedAt)
        let isArchived = !archivedIsNull && archivedText != ""
        guard let id = try? container.decodeIfPresent(String.self, forKey: .id),
              !isArchived, displayed != false, status == "normal" else {
            room = nil
            return
        }
        let kind: ChatMessage.RoomKind = switch try? container.decodeIfPresent(String.self, forKey: .type) {
        case "direct": .direct
        case "private": .group
        default: .other
        }
        room = Room(
            id: id,
            kind: kind,
            title: (try? container.decodeIfPresent(String.self, forKey: .title)) ?? "",
            updatedAt: (try? container.decodeIfPresent(String.self, forKey: .updatedAt)).flatMap(parseISO8601),
            me: (try? container.decodeIfPresent(MemberRefDTO.self, forKey: .me))?.member?.organizationMemberId
        )
    }
}

/// `GET /messenger/v1/channels/{id}/logs`의 항목 하나. 최신순.
struct ChannelLogDTO: Sendable {
    let id: String?
    /// 없거나 읽을 수 없으면 nil. 이런 항목이 있으면 그 방은 덜 읽은 방이 된다.
    let sentAt: Date?
    let text: String?
    let sender: MemberRefDTO?
}

extension ChannelLogDTO: Decodable {
    private enum CodingKeys: String, CodingKey { case id, sentAt, text, sender }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try? container.decodeIfPresent(String.self, forKey: .id)
        sentAt = (try? container.decodeIfPresent(String.self, forKey: .sentAt)).flatMap(parseISO8601)
        text = try? container.decodeIfPresent(String.self, forKey: .text)
        sender = try? container.decodeIfPresent(MemberRefDTO.self, forKey: .sender)
    }
}

/// `GET /common/v1/members/{id}`. `name`만 읽는다.
struct MemberNameDTO: Decodable, Sendable {
    let name: String?

    private enum CodingKeys: String, CodingKey { case name }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try? container.decodeIfPresent(String.self, forKey: .name)
    }
}

// MARK: - 업무

/// `users.from`, `users.to[]`, `users.cc[]`의 항목 하나. `type`은 읽지 않는다. `member`
/// 항목은 `member`를, `group` 항목은 `groupMembers`를, `emailUser` 항목은 `emailName`을
/// 채운다.
struct PostUserDTO: Decodable, Sendable {
    let member: PersonDTO?
    let groupMembers: [PersonDTO]
    let emailName: String?

    private enum CodingKeys: String, CodingKey { case member, group, emailUser }

    private struct Group: Decodable {
        let members: [PersonDTO]?
    }

    private struct EmailUser: Decodable {
        let name: String?
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        member = try? container.decodeIfPresent(PersonDTO.self, forKey: .member)
        groupMembers = (try? container.decodeIfPresent(Group.self, forKey: .group))?.members ?? []
        emailName = (try? container.decodeIfPresent(EmailUser.self, forKey: .emailUser))?.name
    }

    /// 이 항목이 가리키는 모든 사람과, 항목에 함께 온 이름.
    var people: [PersonDTO] { (member.map { [$0] } ?? []) + groupMembers }

    func includes(_ me: MemberID) -> Bool {
        people.contains { $0.organizationMemberId == me }
    }
}

/// 바뀐 업무 목록의 항목 하나. CLI의 `Post` 타입처럼 `id`, `subject`, `project`, `number`,
/// `createdAt`은 필수다. 이 중 하나라도 없는 업무가 있으면 그 페이지가 실패한다.
struct ChangedPostDTO: Sendable {
    let id: String
    let subject: String
    let project: ProjectDTO
    let number: Int
    /// 읽을 수 없으면 nil. 그런 업무는 건너뛴다.
    let createdAt: Date?
    let updatedAt: Date?
    let dueDate: Date?
    let closed: Bool
    let workflowName: String?
    let from: PostUserDTO?
    let to: [PostUserDTO]
    let cc: [PostUserDTO]

    var key: String { "\(project.code)-\(number)" }
}

extension ChangedPostDTO: Decodable {
    private enum CodingKeys: String, CodingKey {
        case id, subject, project, number, createdAt, updatedAt, dueDate, closed, workflow, users
    }

    private struct Workflow: Decodable {
        let name: String?
    }

    private struct Users: Decodable {
        let from: PostUserDTO?
        let to: [PostUserDTO]?
        let cc: [PostUserDTO]?
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        subject = try container.decode(String.self, forKey: .subject)
        project = try container.decode(ProjectDTO.self, forKey: .project)
        number = try container.decode(Int.self, forKey: .number)
        createdAt = parseISO8601(try container.decode(String.self, forKey: .createdAt))
        updatedAt = (try? container.decodeIfPresent(String.self, forKey: .updatedAt)).flatMap(parseISO8601)
        dueDate = (try? container.decodeIfPresent(String.self, forKey: .dueDate)).flatMap(parseISO8601)
        closed = (try? container.decodeIfPresent(Bool.self, forKey: .closed)) == true
        workflowName = (try? container.decodeIfPresent(Workflow.self, forKey: .workflow))?.name
        let users = try? container.decodeIfPresent(Users.self, forKey: .users)
        from = users?.from
        to = users?.to ?? []
        cc = users?.cc ?? []
    }

    /// 이 업무에서 내 역할. 그룹을 통한 참여도 센다.
    func roles(of me: MemberID) -> Set<TaskRole> {
        var roles = Set<TaskRole>()
        if from?.includes(me) == true { roles.insert(.author) }
        if to.contains(where: { $0.includes(me) }) { roles.insert(.assignee) }
        if cc.contains(where: { $0.includes(me) }) { roles.insert(.cc) }
        return roles
    }

    /// 업무에 이름이 나온 모든 사람. 이름 캐시에 쓴다.
    var people: [PersonDTO] { (from?.people ?? []) + (to + cc).flatMap(\.people) }
}

/// `GET /project/v1/projects/{id}/posts/{postId}/logs`의 항목 하나. 댓글과 이벤트가 함께
/// 오고, `type == "comment"`만 남긴다.
struct CommentDTO: Sendable {
    let id: String?
    let type: String?
    let createdAt: Date?
    let creator: MemberRefDTO?
    let content: String?
}

extension CommentDTO: Decodable {
    private enum CodingKeys: String, CodingKey { case id, type, createdAt, creator, body }

    private struct Body: Decodable {
        let content: String?
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try? container.decodeIfPresent(String.self, forKey: .id)
        type = try? container.decodeIfPresent(String.self, forKey: .type)
        createdAt = (try? container.decodeIfPresent(String.self, forKey: .createdAt)).flatMap(parseISO8601)
        creator = try? container.decodeIfPresent(MemberRefDTO.self, forKey: .creator)
        content = (try? container.decodeIfPresent(Body.self, forKey: .body))?.content
    }
}

/// `GET /project/v1/projects/{id}/posts/{postId}`. `body.content`만 읽는다.
struct PostDetailDTO: Decodable, Sendable {
    let content: String?

    private enum CodingKeys: String, CodingKey { case body }

    private struct Body: Decodable {
        let content: String?
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        content = (try? container.decodeIfPresent(Body.self, forKey: .body))?.content
    }
}
