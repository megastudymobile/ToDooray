import Foundation

typealias MemberID = String
typealias ProjectID = String
typealias WorkflowID = String

struct EnvelopeHeader: Decodable {
    let isSuccessful: Bool
    let resultCode: Int
    let resultMessage: String

    private enum CodingKeys: String, CodingKey { case isSuccessful, resultCode, resultMessage }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isSuccessful = try container.decode(Bool.self, forKey: .isSuccessful)
        resultCode = try container.decodeIfPresent(Int.self, forKey: .resultCode) ?? 0
        resultMessage = try container.decodeIfPresent(String.self, forKey: .resultMessage) ?? ""
    }
}

/// Decoded before the payload, so a failed call whose `result` has another shape still
/// surfaces as the API's own error.
struct EnvelopeStatus: Decodable {
    let header: EnvelopeHeader
}

struct Envelope<Payload: Decodable>: Decodable {
    let result: Payload?
    let totalCount: Int?
    /// 메신저 메시지 읽기 호출만 `result` 옆에 보낸다. 더 오래된 메시지가 있으면 true.
    let hasMore: Bool?
}

struct MemberDTO: Decodable, Sendable {
    let id: MemberID
    let name: String?
}

struct ProjectDTO: Decodable, Sendable {
    let id: ProjectID
    let code: String
}

struct MilestoneDTO: Sendable {
    let id: String
    let name: String
    let isClosed: Bool
}

extension MilestoneDTO: Decodable {
    private enum CodingKeys: String, CodingKey { case id, name, status, closedAt }

    /// Only `id` and `name` are verified on the public API, so an unreadable `status` or
    /// `closedAt` keeps the milestone instead of failing the call.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        let status = try? container.decodeIfPresent(String.self, forKey: .status)
        let hasClosedAt = (try? container.decodeNil(forKey: .closedAt)) == false
        isClosed = status == "closed" || hasClosedAt
    }
}

struct WorkflowDTO: Decodable, Sendable {
    let id: WorkflowID
    let workflowClass: WorkflowClass?

    private enum CodingKeys: String, CodingKey { case id, workflowClass = "class" }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(WorkflowID.self, forKey: .id)
        workflowClass = WorkflowClass(lenient: try container.decodeIfPresent(String.self, forKey: .workflowClass))
    }
}

enum WorkflowClass: String, Sendable {
    case backlog, registered, working, closed

    init?(lenient raw: String?) {
        guard let raw, let value = WorkflowClass(rawValue: raw) else { return nil }
        self = value
    }

    var openState: OpenState? {
        switch self {
        case .registered: .registered
        case .working: .working
        case .backlog, .closed: nil
        }
    }
}

struct WorkflowTable: Sendable {
    /// Workflows whose class is unknown are absent, so they read as "not found".
    let classes: [WorkflowID: WorkflowClass]
    let fetchedAt: Date
}

struct PostDTO: Sendable {
    let id: String
    let subject: String
    let project: ProjectDTO
    let milestone: MilestoneDTO?
    let number: Int
    let priority: String?
    let dueDate: String?
    let workflowClass: WorkflowClass?
    let updatedAt: String
    let assignees: [Assignee]
}

extension PostDTO: Decodable {
    private enum CodingKeys: String, CodingKey {
        case id, subject, project, milestone, number, priority, dueDate, workflowClass, updatedAt, users
    }

    private struct Users: Decodable {
        let to: [Assignee]
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        subject = try container.decode(String.self, forKey: .subject)
        project = try container.decode(ProjectDTO.self, forKey: .project)
        milestone = try container.decodeIfPresent(MilestoneDTO.self, forKey: .milestone)
        number = try container.decode(Int.self, forKey: .number)
        priority = try container.decodeIfPresent(String.self, forKey: .priority)
        dueDate = try container.decodeIfPresent(String.self, forKey: .dueDate)
        workflowClass = WorkflowClass(lenient: try container.decodeIfPresent(String.self, forKey: .workflowClass))
        updatedAt = try container.decode(String.self, forKey: .updatedAt)
        assignees = try container.decode(Users.self, forKey: .users).to
    }
}

/// One `users.to[]` entry. The shape depends on `type`.
enum Assignee: Sendable {
    case member(memberID: MemberID, workflowID: WorkflowID?)
    case group(members: [GroupMember])
    /// Any other `type`, or an entry without a member id. It cannot be me.
    case other

    struct GroupMember: Sendable {
        let memberID: MemberID
        let workflowID: WorkflowID?
    }
}

extension Assignee: Decodable {
    private enum CodingKeys: String, CodingKey { case type, member, workflow, group }

    private struct Member: Decodable {
        let organizationMemberId: MemberID?
    }

    private struct Workflow: Decodable {
        let id: WorkflowID?
    }

    private struct Group: Decodable {
        let members: [Entry]?

        struct Entry: Decodable {
            let organizationMemberId: MemberID?
            let workflowId: WorkflowID?
        }
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decodeIfPresent(String.self, forKey: .type) {
        case "member":
            guard let memberID = try container.decodeIfPresent(Member.self, forKey: .member)?.organizationMemberId else {
                self = .other
                return
            }
            let workflowID = try container.decodeIfPresent(Workflow.self, forKey: .workflow)?.id
            self = .member(memberID: memberID, workflowID: workflowID)
        case "group":
            let entries = try container.decodeIfPresent(Group.self, forKey: .group)?.members ?? []
            self = .group(members: entries.compactMap { entry in
                entry.organizationMemberId.map { GroupMember(memberID: $0, workflowID: entry.workflowId) }
            })
        default:
            self = .other
        }
    }
}

extension Priority {
    init(wire: String?) {
        switch wire {
        case "highest": self = .highest
        case "high": self = .high
        case "normal": self = .normal
        case "low": self = .low
        default: self = .none
        }
    }
}

func parseISO8601(_ text: String) -> Date? {
    (try? Date.ISO8601FormatStyle().parse(text))
        ?? (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text))
}

extension DoorayTask {
    init(_ post: PostDTO, state: OpenState, isDirectlyAssigned: Bool) throws(DoorayError) {
        // An unreadable deadline is an error, never "no due date": the app must not hide one.
        var dueDate: Date?
        if let raw = post.dueDate {
            guard let parsed = parseISO8601(raw) else { throw .invalidResponse("posts[\(post.id)].dueDate") }
            dueDate = parsed
        }
        guard let updatedAt = parseISO8601(post.updatedAt) else {
            throw .invalidResponse("posts[\(post.id)].updatedAt")
        }
        self.init(
            id: post.id,
            projectID: post.project.id,
            projectCode: post.project.code,
            milestone: post.milestone.map { Milestone(id: $0.id, name: $0.name) },
            number: post.number,
            subject: post.subject,
            priority: Priority(wire: post.priority),
            dueDate: dueDate,
            updatedAt: updatedAt,
            state: state,
            isDirectlyAssigned: isDirectlyAssigned
        )
    }
}

struct Page: Sendable {
    let index: Int
    let size: Int
}

enum Endpoint: Sendable {
    case me
    case projects
    case workflows(ProjectID)
    case milestones(ProjectID)
    case posts(ProjectID, assignee: MemberID)
    case member(MemberID)
    case channels
    case channelLogs(String, size: Int)
    /// 최근에 바뀐 순. `updatedSince`는 하한의 ISO 8601 텍스트다.
    case changedPosts(ProjectID, updatedSince: String)
    /// 최신 댓글 순. 크기는 페이지 값이 정한다.
    case comments(ProjectID, postID: String)
    /// 업무 하나. 읽기(GET)와 고치기(PUT)가 같은 경로다.
    case post(ProjectID, postID: String)
    /// 업무 완료(POST). 모든 담당자의 상태가 완료로 바뀐다.
    case setDone(ProjectID, postID: String)
    /// 댓글 남기기(POST).
    case newComment(ProjectID, postID: String)

    /// `base` may carry a path prefix, so the path is appended to it.
    func url(base: URL, page: Page?) -> URL {
        let path: String
        var query: [URLQueryItem] = []
        switch self {
        case .me:
            path = "common/v1/members/me"
        case .projects:
            path = "project/v1/projects"
            query.append(URLQueryItem(name: "member", value: "me"))
        case .workflows(let project):
            path = "project/v1/projects/\(project)/workflows"
        case .milestones(let project):
            path = "project/v1/projects/\(project)/milestones"
        case .posts(let project, let assignee):
            path = "project/v1/projects/\(project)/posts"
            query.append(URLQueryItem(name: "toMemberIds", value: assignee))
            query.append(URLQueryItem(name: "postWorkflowClasses", value: "registered,working"))
        case .member(let member):
            path = "common/v1/members/\(member)"
        case .channels:
            path = "messenger/v1/channels"
        case .channelLogs(let room, let size):
            path = "messenger/v1/channels/\(room)/logs"
            query.append(URLQueryItem(name: "size", value: String(size)))
        case .changedPosts(let project, let updatedSince):
            path = "project/v1/projects/\(project)/posts"
            query.append(URLQueryItem(name: "order", value: "-postUpdatedAt"))
            query.append(URLQueryItem(name: "updatedAt", value: updatedSince))
        case .comments(let project, let post):
            path = "project/v1/projects/\(project)/posts/\(post)/logs"
            query.append(URLQueryItem(name: "order", value: "-createdAt"))
        case .post(let project, let post):
            path = "project/v1/projects/\(project)/posts/\(post)"
        case .setDone(let project, let post):
            path = "project/v1/projects/\(project)/posts/\(post)/set-done"
        case .newComment(let project, let post):
            path = "project/v1/projects/\(project)/posts/\(post)/logs"
        }
        if let page {
            query.append(URLQueryItem(name: "page", value: String(page.index)))
            query.append(URLQueryItem(name: "size", value: String(page.size)))
        }
        let url = base.appending(path: path)
        guard !query.isEmpty, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        components.queryItems = query
        // Foundation은 "+"를 그대로 두는데, 서버는 이를 공백으로 읽는다. "+09:00" 같은
        // 시간대 오프셋이 그대로 도착해야 한다.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url ?? url
    }
}
