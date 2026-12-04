// Author: JunyoungJung · 2026-12-02
import DooraySync
import Foundation

/// AI 실행 한 번이 판단할 모든 것. JSON은 인자가 아니라 표준 입력으로 넘긴다. 하루치 메시지는
/// macOS 인자 길이 한도를 넘을 수 있기 때문이다.
///
/// JSON 모양은 `Prompts/common.md`가 설명한다. 두레이 항목마다 저장 형식의 `ItemRef`가 붙어 있어
/// 답이 그 항목을 그대로 가리킬 수 있다. 인코딩과 디코딩은 손실이 없어서, 이 모양의 fixture로
/// 같은 수집 결과를 다시 만들 수 있다.
public struct BriefingInput: Codable, Hashable, Sendable {
    public let kind: Briefing.Kind
    public let now: Date
    /// JSON의 모든 시각을 쓰는 시간대이자 "오늘"의 기준.
    public let timeZone: TimeZone
    public let context: WorkContext
    /// 이번 실행에서 메신저를 수집하지 않았으면 nil.
    public let messenger: MessengerScan?
    /// 이번 실행에서 업무를 수집하지 않았으면 nil.
    public let tasks: TaskScan?
    /// 이번 실행에서 AI가 Slack을 읽으면 안 되면 nil.
    public let slack: SlackCheckpoint?
    /// 입력의 두레이·메일 항목 가운데 오늘 이미 할 일로 알린 것. 실시간 브리핑과 전체 브리핑이 모두
    /// 채운다. JSON에서는 그 항목에 `reported: true`로 붙는다. Slack 항목은 `slack.reported`에 있다.
    public let reported: Set<ItemRef>
    /// 이번 실행에서 메일을 수집하지 않았으면 nil. 메일 계정이 없거나 꺼져 있어도 nil이다.
    public let mail: MailScan?

    public init(
        kind: Briefing.Kind,
        now: Date,
        timeZone: TimeZone = .current,
        context: WorkContext,
        messenger: MessengerScan?,
        tasks: TaskScan?,
        slack: SlackCheckpoint?,
        reported: Set<ItemRef> = [],
        mail: MailScan? = nil
    ) {
        self.kind = kind
        self.now = now
        self.timeZone = timeZone
        self.context = context
        self.messenger = messenger
        self.tasks = tasks
        self.slack = slack
        self.mail = mail
        // 입력에 없는 항목의 표시는 JSON에 실을 곳이 없으므로 처음부터 뺀다.
        self.reported = reported.filter { Self.items(messenger: messenger, tasks: tasks, mail: mail)[$0] != nil }
    }

    /// 입력에 든 두레이 항목과 받은 시각. 답은 이 항목과, AI가 직접 읽는 Slack만 가리킬 수 있다.
    var knownItems: [ItemRef: Date] {
        Self.items(messenger: messenger, tasks: tasks, mail: mail)
    }

    private static func items(messenger: MessengerScan?, tasks: TaskScan?, mail: MailScan?) -> [ItemRef: Date] {
        var items: [ItemRef: Date] = [:]
        for message in messenger?.messages ?? [] {
            items[.chat(roomID: message.roomID, messageID: message.id)] = message.sentAt
        }
        for task in tasks?.tasks ?? [] {
            items[.task(postID: task.id)] = task.updatedAt
            for comment in task.comments {
                items[.comment(postID: comment.postID, commentID: comment.id)] = comment.createdAt
            }
        }
        for other in tasks?.others ?? [] {
            items[.task(postID: other.id)] = other.createdAt
        }
        for message in mail?.messages ?? [] {
            items[.mail(uidValidity: message.uidValidity, uid: message.uid)] = message.receivedAt
        }
        return items
    }
}

/// 요청이 누구를 향한 것인지 판단하도록 앱이 AI에게 알려 주는 나와 내 일의 맥락. 앱은 메모리에서
/// 만든다(`init(memory:myName:slackWorkspace:)`). 확인 요청과 묻지 않는 항목은 판단에 쓰지 않으므로
/// 넣지 않는다.
public struct WorkContext: Codable, Hashable, Sendable {
    public struct Me: Codable, Hashable, Sendable {
        public var name: String
        public var team: String
        public var role: String
        /// 요즘 집중하는 일.
        public var focus: String

        public init(name: String, team: String = "", role: String = "", focus: String = "") {
            self.name = name
            self.team = team
            self.role = role
            self.focus = focus
        }
    }

    public struct Person: Codable, Hashable, Sendable {
        public var name: String
        public var team: String
        public var role: String
        /// 사용자가 적은 메모.
        public var note: String

        public init(name: String, team: String = "", role: String = "", note: String = "") {
            self.name = name
            self.team = team
            self.role = role
            self.note = note
        }
    }

    public struct Project: Codable, Hashable, Sendable {
        public var name: String
        /// 진행, 관찰, 종료 중 하나. 모르면 빈 문자열.
        public var status: String
        public var myRole: String
        public var note: String

        public init(name: String, status: String, myRole: String = "", note: String = "") {
            self.name = name
            self.status = status
            self.myRole = myRole
            self.note = note
        }
    }

    /// 약어나 사내 용어와 그 뜻.
    public struct Term: Codable, Hashable, Sendable {
        public var name: String
        public var note: String

        public init(name: String, note: String) {
            self.name = name
            self.note = note
        }
    }

    public var me: Me?
    /// 읽을 Slack 워크스페이스. 비어 있으면 커넥터에 연결된 워크스페이스를 쓴다.
    public var slackWorkspace: String
    public var projects: [Project]
    public var people: [Person]
    public var terms: [Term]
    /// 사용자가 직접 적은 판단 규칙. 번호 순서대로.
    public var rules: [String]

    public init(
        me: Me? = nil, slackWorkspace: String = "", projects: [Project] = [], people: [Person] = [], terms: [Term] = [], rules: [String] = []
    ) {
        self.me = me
        self.slackWorkspace = slackWorkspace
        self.projects = projects
        self.people = people
        self.terms = terms
        self.rules = rules
    }

    /// 메모리로 만든 맥락. 내 이름은 Dooray 계정 이름(`myName`)이고, 없으면 기존 메모리에서 가져온
    /// 이름이다. 사람·프로젝트·용어는 이름 순서다.
    public init(memory: Memory, myName: String, slackWorkspace: String) {
        let name = myName.isEmpty ? memory.me[.name] ?? "" : myName
        let me = Me(name: name, team: memory.me[.team] ?? "", role: memory.me[.role] ?? "", focus: memory.me[.focus] ?? "")
        self.init(
            me: me == Me(name: "") ? nil : me,
            slackWorkspace: slackWorkspace,
            projects: memory.projects.sorted { $0.key < $1.key }.map { name, entry in
                Project(name: name, status: entry[.status] ?? "", myRole: entry[.myRole] ?? "", note: entry[.note] ?? "")
            },
            people: memory.people.sorted { $0.key < $1.key }.map { name, entry in
                Person(name: name, team: entry[.team] ?? "", role: entry[.role] ?? "", note: entry[.note] ?? "")
            },
            terms: memory.terms.sorted { $0.key < $1.key }.map { name, entry in Term(name: name, note: entry[.note] ?? "") },
            rules: memory.rules.map(\.text)
        )
    }

    // 메모리 전의 fixture(메모·용어·집중하는 일이 없는 맥락)도 읽는다.
    private enum CodingKeys: String, CodingKey {
        case me, slackWorkspace, projects, people, terms, rules
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        me = try container.decodeIfPresent(Me.self, forKey: .me)
        slackWorkspace = try container.decode(String.self, forKey: .slackWorkspace)
        projects = try container.decode([Project].self, forKey: .projects)
        people = try container.decode([Person].self, forKey: .people)
        terms = try container.decodeIfPresent([Term].self, forKey: .terms) ?? []
        rules = try container.decode([String].self, forKey: .rules)
    }
}

extension WorkContext.Me {
    private enum CodingKeys: String, CodingKey {
        case name, team, role, focus
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        team = try container.decode(String.self, forKey: .team)
        role = try container.decode(String.self, forKey: .role)
        focus = try container.decodeIfPresent(String.self, forKey: .focus) ?? ""
    }
}

extension WorkContext.Person {
    private enum CodingKeys: String, CodingKey {
        case name, team, role, note
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        team = try container.decode(String.self, forKey: .team)
        role = try container.decode(String.self, forKey: .role)
        note = try container.decodeIfPresent(String.self, forKey: .note) ?? ""
    }
}

extension WorkContext.Project {
    private enum CodingKeys: String, CodingKey {
        case name, status, myRole, note
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        status = try container.decode(String.self, forKey: .status)
        myRole = try container.decode(String.self, forKey: .myRole)
        note = try container.decodeIfPresent(String.self, forKey: .note) ?? ""
    }
}

/// 지난번 Slack 확인이 멈춘 곳.
public struct SlackCheckpoint: Codable, Hashable, Sendable {
    /// 오늘 아직 Slack을 읽지 않았으면 nil.
    public let checkedAt: Date?
    /// 오늘 이미 알린 Slack 항목.
    public let reported: [ItemRef]

    public init(checkedAt: Date?, reported: [ItemRef]) {
        self.checkedAt = checkedAt
        self.reported = reported.filter { $0.source == .slack }
    }
}

// MARK: - JSON

extension BriefingInput {
    private enum CodingKeys: String, CodingKey {
        case kind, now, timeZone, context, messenger, tasks, slack, mail
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let zoneName = try container.decode(String.self, forKey: .timeZone)
        guard let zone = TimeZone(identifier: zoneName) else {
            throw DecodingError.dataCorruptedError(forKey: .timeZone, in: container, debugDescription: "Unknown time zone \(zoneName)")
        }
        kind = try container.decode(Briefing.Kind.self, forKey: .kind)
        now = try container.decode(Date.self, forKey: .now)
        timeZone = zone
        context = try container.decode(WorkContext.self, forKey: .context)
        let messengerWire = try container.decodeIfPresent(MessengerWire.self, forKey: .messenger)
        let tasksWire = try container.decodeIfPresent(TaskScanWire.self, forKey: .tasks)
        messenger = try messengerWire?.scan()
        tasks = try tasksWire?.scan()
        slack = try container.decodeIfPresent(SlackCheckpoint.self, forKey: .slack)
        let mailWire = try container.decodeIfPresent(MailWire.self, forKey: .mail)
        mail = try mailWire?.scan()
        reported = (messengerWire?.reportedRefs ?? [])
            .union(tasksWire?.reportedRefs ?? [])
            .union(mailWire?.reportedRefs ?? [])
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(kind, forKey: .kind)
        try container.encode(now, forKey: .now)
        try container.encode(timeZone.identifier, forKey: .timeZone)
        try container.encode(context, forKey: .context)
        try container.encode(messenger.map { MessengerWire($0, reported: reported) }, forKey: .messenger)
        try container.encode(tasks.map { TaskScanWire($0, reported: reported) }, forKey: .tasks)
        try container.encode(slack, forKey: .slack)
        try container.encode(mail.map { MailWire($0, reported: reported) }, forKey: .mail)
    }

    /// 실행기가 읽는 JSON. 시각은 입력의 시간대 오프셋으로 쓰고, 같은 입력이 늘 같은 글이 되게
    /// 키를 정렬한다.
    func json() throws -> Data {
        let encoder = JSONEncoder()
        let style = Date.ISO8601FormatStyle(timeZoneSeparator: .colon, timeZone: timeZone)
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(date.formatted(style))
        }
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    /// `json()`이 쓴 JSON이나 같은 모양의 fixture를 읽는다.
    static func decode(from data: Data) throws -> BriefingInput {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(BriefingInput.self, from: data)
    }
}

/// 입력의 메신저 부분. 메시지마다 방 이름을 붙여 AI가 두 목록을 맞춰 볼 필요가 없게 한다.
private struct MessengerWire: Codable {
    struct Message: Codable {
        let ref: ItemRef
        let roomKind: String
        let room: String
        let from: String
        let mine: Bool
        let bot: Bool
        let at: Date
        let text: String
        /// 오늘 이미 할 일로 알린 메시지면 true. 아니면 키가 없다.
        let reported: Bool?
    }

    let messages: [Message]
    let checkedRooms: [String: Date]
    let roomCount: Int
    let faults: Int
    let gaps: Int
    let unidentified: Int

    init(_ scan: MessengerScan, reported: Set<ItemRef>) {
        messages = scan.messages.map { message in
            let (from, mine, bot): (String, Bool, Bool) = switch message.sender {
            case .member(let name, let isMe): (name, isMe, false)
            case .bot: ("", false, true)
            }
            let ref = ItemRef.chat(roomID: message.roomID, messageID: message.id)
            return Message(
                ref: ref,
                roomKind: message.roomKind.rawValue, room: message.roomTitle,
                from: from, mine: mine, bot: bot, at: message.sentAt, text: message.text,
                reported: reported.contains(ref) ? true : nil
            )
        }
        checkedRooms = scan.checked
        roomCount = scan.roomCount
        faults = scan.faults
        gaps = scan.gaps
        unidentified = scan.unidentified
    }

    var reportedRefs: Set<ItemRef> {
        Set(messages.filter { $0.reported == true }.map(\.ref))
    }

    func scan() throws -> MessengerScan {
        let rebuilt = try messages.map { message in
            guard case .chat(let roomID, let id) = message.ref else {
                throw WireError.unexpectedRef(message.ref.description)
            }
            return ChatMessage(
                roomID: roomID, id: id, sentAt: message.at,
                roomKind: ChatMessage.RoomKind(rawValue: message.roomKind) ?? .other,
                roomTitle: message.room,
                sender: message.bot ? .bot : .member(name: message.from, isMe: message.mine),
                text: message.text
            )
        }
        return MessengerScan(messages: rebuilt, checked: checkedRooms, roomCount: roomCount, faults: faults, gaps: gaps, unidentified: unidentified)
    }
}

/// 입력의 업무 부분.
private struct TaskScanWire: Codable {
    struct Comment: Codable {
        let ref: ItemRef
        let at: Date
        let from: String
        let mine: Bool
        let text: String
        let reported: Bool?
    }

    struct Task: Codable {
        let ref: ItemRef
        let projectID: String
        let project: String
        let number: Int
        let subject: String
        /// `assignee`, `cc`, `author` 순서.
        let roles: [String]
        let author: String
        let new: Bool
        let updated: Date
        let due: Date?
        let workflow: String
        let closed: Bool
        let body: String?
        let comments: [Comment]
        let reported: Bool?
    }

    struct Other: Codable {
        let ref: ItemRef
        let project: String
        let number: Int
        let subject: String
        let author: String
        let created: Date
        let reported: Bool?
    }

    struct Issue: Codable {
        /// `ScanIssue`의 case 이름.
        let issue: String
        /// 프로젝트 코드나 업무 키. `projectsFailed`와 `projectLimit`은 빈 문자열.
        let target: String
    }

    let tasks: [Task]
    let others: [Other]
    let projectCount: Int
    let issues: [Issue]
    let since: Date
    let checkedAt: Date

    private static let roleOrder: [TaskRole] = [.assignee, .cc, .author]

    init(_ scan: TaskScan, reported: Set<ItemRef>) {
        func mark(_ ref: ItemRef) -> Bool? { reported.contains(ref) ? true : nil }
        tasks = scan.tasks.map { task in
            Task(
                ref: .task(postID: task.id), projectID: task.projectID, project: task.projectCode, number: task.number,
                subject: task.subject, roles: Self.roleOrder.filter(task.roles.contains).map(\.rawValue),
                author: task.authorName, new: task.isNew, updated: task.updatedAt, due: task.dueDate,
                workflow: task.workflowName, closed: task.closed, body: task.body,
                comments: task.comments.map { comment in
                    let ref = ItemRef.comment(postID: comment.postID, commentID: comment.id)
                    return Comment(
                        ref: ref, at: comment.createdAt,
                        from: comment.authorName, mine: comment.isMine, text: comment.text, reported: mark(ref)
                    )
                },
                reported: mark(.task(postID: task.id))
            )
        }
        others = scan.others.map { other in
            Other(
                ref: .task(postID: other.id), project: other.projectCode, number: other.number, subject: other.subject,
                author: other.authorName, created: other.createdAt, reported: mark(.task(postID: other.id))
            )
        }
        projectCount = scan.projectCount
        issues = scan.issues.map(Self.issue)
        since = scan.since
        checkedAt = scan.checkedAt
    }

    var reportedRefs: Set<ItemRef> {
        var refs = Set<ItemRef>()
        for task in tasks {
            if task.reported == true { refs.insert(task.ref) }
            refs.formUnion(task.comments.filter { $0.reported == true }.map(\.ref))
        }
        refs.formUnion(others.filter { $0.reported == true }.map(\.ref))
        return refs
    }

    func scan() throws -> TaskScan {
        let rebuiltTasks = try tasks.map { task in
            guard case .task(let id) = task.ref else { throw WireError.unexpectedRef(task.ref.description) }
            let comments = try task.comments.map { comment in
                guard case .comment(let postID, let commentID) = comment.ref else { throw WireError.unexpectedRef(comment.ref.description) }
                return TaskComment(postID: postID, id: commentID, createdAt: comment.at, authorName: comment.from, isMine: comment.mine, text: comment.text)
            }
            let roles = try task.roles.map { name in
                guard let role = TaskRole(rawValue: name) else { throw WireError.unknownValue(name) }
                return role
            }
            return TaskChange(
                id: id, projectID: task.projectID, projectCode: task.project, number: task.number, subject: task.subject,
                roles: Set(roles), authorName: task.author, isNew: task.new, updatedAt: task.updated, dueDate: task.due,
                workflowName: task.workflow, closed: task.closed, body: task.body, comments: comments
            )
        }
        let rebuiltOthers = try others.map { other in
            guard case .task(let id) = other.ref else { throw WireError.unexpectedRef(other.ref.description) }
            return NewTaskElsewhere(id: id, projectCode: other.project, number: other.number, subject: other.subject, authorName: other.author, createdAt: other.created)
        }
        return TaskScan(
            tasks: rebuiltTasks, others: rebuiltOthers, projectCount: projectCount,
            issues: try issues.map(Self.scanIssue), since: since, checkedAt: checkedAt
        )
    }

    private static func issue(_ issue: ScanIssue) -> Issue {
        switch issue {
        case .projectsFailed: Issue(issue: "projectsFailed", target: "")
        case .projectLimit: Issue(issue: "projectLimit", target: "")
        case .postsFailed(let code): Issue(issue: "postsFailed", target: code)
        case .postLimit(let code): Issue(issue: "postLimit", target: code)
        case .commentsFailed(let key): Issue(issue: "commentsFailed", target: key)
        case .commentLimit(let key): Issue(issue: "commentLimit", target: key)
        case .postFailed(let key): Issue(issue: "postFailed", target: key)
        }
    }

    private static func scanIssue(_ issue: Issue) throws -> ScanIssue {
        switch issue.issue {
        case "projectsFailed": .projectsFailed
        case "projectLimit": .projectLimit
        case "postsFailed": .postsFailed(issue.target)
        case "postLimit": .postLimit(issue.target)
        case "commentsFailed": .commentsFailed(issue.target)
        case "commentLimit": .commentLimit(issue.target)
        case "postFailed": .postFailed(issue.target)
        default: throw WireError.unknownValue(issue.issue)
        }
    }
}

/// 입력의 메일 부분. 메일마다 `mail:<UIDVALIDITY>:<UID>` 참조를 붙인다. 본문은 앱이 읽은 최근
/// 메일에만 있다.
private struct MailWire: Codable {
    struct Message: Codable {
        let ref: ItemRef
        let from: String
        let subject: String
        let at: Date
        let seen: Bool
        let body: String?
        let bodyFromHTML: Bool?
        let bodyTruncated: Bool?
        /// 오늘 이미 할 일로 알린 메일이면 true. 아니면 키가 없다.
        let reported: Bool?
    }

    let messages: [Message]
    let complete: Bool
    let since: Date
    let checkedAt: Date
    let uidValidity: String

    init(_ scan: MailScan, reported: Set<ItemRef>) {
        messages = scan.messages.map { message in
            let ref = ItemRef.mail(uidValidity: message.uidValidity, uid: message.uid)
            return Message(
                ref: ref,
                from: message.from, subject: message.subject, at: message.receivedAt, seen: message.seen,
                body: message.body?.text, bodyFromHTML: message.body?.fromHTML, bodyTruncated: message.body?.truncated,
                reported: reported.contains(ref) ? true : nil
            )
        }
        complete = scan.complete
        since = scan.since
        checkedAt = scan.checkedAt
        uidValidity = scan.uidValidity
    }

    var reportedRefs: Set<ItemRef> {
        Set(messages.filter { $0.reported == true }.map(\.ref))
    }

    func scan() throws -> MailScan {
        let rebuilt = try messages.map { message in
            guard case .mail(let uidValidity, let uid) = message.ref else { throw WireError.unexpectedRef(message.ref.description) }
            let body = message.body.map { text in
                MailBody(uid: uid, text: text, fromHTML: message.bodyFromHTML ?? false, truncated: message.bodyTruncated ?? false)
            }
            return MailMessage(
                uidValidity: uidValidity, uid: uid, receivedAt: message.at, from: message.from,
                subject: message.subject, seen: message.seen, body: body
            )
        }
        return MailScan(uidValidity: uidValidity, messages: rebuilt, complete: complete, since: since, checkedAt: checkedAt)
    }
}

private enum WireError: Error {
    case unexpectedRef(String)
    case unknownValue(String)
}
