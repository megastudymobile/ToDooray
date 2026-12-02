// Author: JunyoungJung · 2026-12-02
import Foundation

// Wire shapes that only the briefing scans read. Fields the scans can live without are read
// leniently with `try?`, so one odd room, message or comment is skipped instead of failing
// the whole call.

/// `{ "organizationMemberId": "…", "name": "…" }`. `name` is often absent or null.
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

/// `{ "type": "member", "member": { "organizationMemberId": … } }`, the shape of a room's `me`,
/// a message's `sender` and a comment's `creator`.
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

// MARK: - Messenger

/// A room worth reading, after archived, hidden and abnormal rooms are dropped.
struct Room: Sendable {
    let id: String
    let kind: ChatMessage.RoomKind
    let title: String
    let updatedAt: Date?
    /// My member id in this room. nil when the room does not say, and then the room counts
    /// as unidentified.
    let me: MemberID?
}

/// One entry of `GET /messenger/v1/channels`.
struct ChannelDTO: Sendable {
    let room: Room?
}

extension ChannelDTO: Decodable {
    private enum CodingKeys: String, CodingKey { case id, type, title, status, displayed, archivedAt, updatedAt, me }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let status = (try? container.decodeIfPresent(String.self, forKey: .status)) ?? "normal"
        let displayed = try? container.decodeIfPresent(Bool.self, forKey: .displayed)
        // Any present, non-null, non-empty `archivedAt` means archived.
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

/// One entry of `GET /messenger/v1/channels/{id}/logs`, newest first.
struct ChannelLogDTO: Sendable {
    let id: String?
    /// nil when missing or unreadable. Such an entry makes the room incomplete.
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

/// `GET /common/v1/members/{id}`. Only `name` is read.
struct MemberNameDTO: Decodable, Sendable {
    let name: String?

    private enum CodingKeys: String, CodingKey { case name }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try? container.decodeIfPresent(String.self, forKey: .name)
    }
}

// MARK: - Tasks

/// One `users.from`, `users.to[]` or `users.cc[]` entry. `type` is not read: a `member`
/// entry fills `member`, a `group` entry fills `groupMembers`, an `emailUser` entry fills
/// `emailName`.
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

    /// Everyone this entry names, with the names it carries.
    var people: [PersonDTO] { (member.map { [$0] } ?? []) + groupMembers }

    func includes(_ me: MemberID) -> Bool {
        people.contains { $0.organizationMemberId == me }
    }
}

/// One entry of the changed-posts list. `id`, `subject`, `project`, `number` and `createdAt`
/// are required, as in the CLI's `Post` type; a post without them fails the page.
struct ChangedPostDTO: Sendable {
    let id: String
    let subject: String
    let project: ProjectDTO
    let number: Int
    /// nil when unreadable. Such a post is skipped.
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

    /// My roles on this post. Membership through a group counts.
    func roles(of me: MemberID) -> Set<TaskRole> {
        var roles = Set<TaskRole>()
        if from?.includes(me) == true { roles.insert(.author) }
        if to.contains(where: { $0.includes(me) }) { roles.insert(.assignee) }
        if cc.contains(where: { $0.includes(me) }) { roles.insert(.cc) }
        return roles
    }

    /// Everyone named on the post, for the name cache.
    var people: [PersonDTO] { (from?.people ?? []) + (to + cc).flatMap(\.people) }
}

/// One entry of `GET /project/v1/projects/{id}/posts/{postId}/logs`. Both comments and
/// events come back; only `type == "comment"` is kept.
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

/// `GET /project/v1/projects/{id}/posts/{postId}`. Only `body.content` is read.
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
