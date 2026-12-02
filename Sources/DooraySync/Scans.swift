// Author: JunyoungJung · 2026-12-02
import Foundation

// What the briefing scans return. `DoorayClient.scanMessenger` and `scanTaskChanges` build
// these; the public initializers exist so other targets can write rule tests with them.

// MARK: - Messenger

/// One messenger message inside the scan window. Bot messages appear only when they carry
/// an urgent word (`ChatMessage.urgentWords`).
public struct ChatMessage: Sendable, Hashable {
    public enum RoomKind: String, Sendable, Hashable {
        /// A 1:1 room. The API's `type` is `direct`.
        case direct
        /// A group room. The API's `type` is `private`.
        case group
        case other
    }

    public enum Sender: Sendable, Hashable {
        /// `name` is empty when the member lookup failed.
        case member(name: String, isMe: Bool)
        /// Any sender whose `type` is not `member`, including a message without a sender.
        case bot
    }

    /// Bot messages are kept only when their text contains one of these, case-sensitively.
    public static let urgentWords = ["장애", "긴급", "서비스 중단", "오류 발생", "incident", "critical"]

    public let roomID: String
    public let id: String
    public let sentAt: Date
    public let roomKind: RoomKind
    /// Often empty for direct rooms. At most 100 characters.
    public let roomTitle: String
    public let sender: Sender
    /// As sent, at most 950 characters.
    public let text: String

    public init(roomID: String, id: String, sentAt: Date, roomKind: RoomKind, roomTitle: String, sender: Sender, text: String) {
        self.roomID = roomID
        self.id = id
        self.sentAt = sentAt
        self.roomKind = roomKind
        self.roomTitle = roomTitle
        self.sender = sender
        self.text = text
    }

    public static func isUrgent(_ text: String) -> Bool {
        urgentWords.contains { text.contains($0) }
    }
}

/// The result of one messenger scan. A room that could not be read completely is counted in
/// `faults`, `gaps` or `unidentified` and left out of `checked`, so the next scan reads it
/// again from the same lower bound.
public struct MessengerScan: Sendable, Hashable {
    /// Rooms in order of their last change, newest first; each room's messages oldest first.
    public let messages: [ChatMessage]
    /// Rooms read completely up to the scan's `now`, keyed by room id. Pass these back as
    /// `since` next time.
    public let checked: [String: Date]
    /// Open rooms in the channel list. Archived, hidden and abnormal rooms are not counted.
    public let roomCount: Int
    /// Log reads that failed. 401 and cancellation throw instead.
    public let faults: Int
    /// Rooms whose 50 newest messages were all inside the window, plus rooms with a message
    /// whose `sentAt` could not be read. Older messages may be missing.
    public let gaps: Int
    /// Rooms that did not say which member I am. Their messages are left out.
    public let unidentified: Int

    public var isComplete: Bool { faults == 0 && gaps == 0 && unidentified == 0 }

    public init(messages: [ChatMessage], checked: [String: Date], roomCount: Int, faults: Int, gaps: Int, unidentified: Int) {
        self.messages = messages
        self.checked = checked
        self.roomCount = roomCount
        self.faults = faults
        self.gaps = gaps
        self.unidentified = unidentified
    }
}

// MARK: - Tasks

/// How a task involves me. Membership through a group counts.
public enum TaskRole: String, Sendable, Hashable {
    /// `users.to`
    case assignee
    /// `users.cc`
    case cc
    /// `users.from`
    case author
}

public struct TaskComment: Sendable, Hashable {
    public let postID: String
    public let id: String
    public let createdAt: Date
    /// Empty when the member lookup failed.
    public let authorName: String
    public let isMine: Bool
    /// Plain text, at most 500 characters.
    public let text: String

    public init(postID: String, id: String, createdAt: Date, authorName: String, isMine: Bool, text: String) {
        self.postID = postID
        self.id = id
        self.createdAt = createdAt
        self.authorName = authorName
        self.isMine = isMine
        self.text = text
    }
}

/// A task that involves me and changed inside the scan window.
public struct TaskChange: Sendable, Hashable, Identifiable {
    public let id: String
    public let projectID: String
    public let projectCode: String
    public let number: Int
    /// At most 200 characters.
    public let subject: String
    public let roles: Set<TaskRole>
    public let authorName: String
    /// Created inside the window.
    public let isNew: Bool
    public let updatedAt: Date
    /// nil when there is none or it could not be read.
    public let dueDate: Date?
    /// The task's overall workflow name, at most 50 characters.
    public let workflowName: String
    public let closed: Bool
    /// The start of the body as plain text, at most 700 characters. Only new tasks carry it;
    /// nil for the rest and when the read failed.
    public let body: String?
    /// Comments inside the window, oldest first. At most the 20 newest are read.
    public let comments: [TaskComment]

    public var key: String { "\(projectCode)-\(number)" }

    public init(
        id: String, projectID: String, projectCode: String, number: Int, subject: String,
        roles: Set<TaskRole>, authorName: String, isNew: Bool, updatedAt: Date, dueDate: Date?,
        workflowName: String, closed: Bool, body: String?, comments: [TaskComment]
    ) {
        self.id = id
        self.projectID = projectID
        self.projectCode = projectCode
        self.number = number
        self.subject = subject
        self.roles = roles
        self.authorName = authorName
        self.isNew = isNew
        self.updatedAt = updatedAt
        self.dueDate = dueDate
        self.workflowName = workflowName
        self.closed = closed
        self.body = body
        self.comments = comments
    }
}

/// A task created inside the window in one of my projects that does not involve me. Kept
/// for conversation summaries only.
public struct NewTaskElsewhere: Sendable, Hashable, Identifiable {
    public let id: String
    public let projectCode: String
    public let number: Int
    /// At most 150 characters.
    public let subject: String
    public let authorName: String
    public let createdAt: Date

    public var key: String { "\(projectCode)-\(number)" }

    public init(id: String, projectCode: String, number: Int, subject: String, authorName: String, createdAt: Date) {
        self.id = id
        self.projectCode = projectCode
        self.number = number
        self.subject = subject
        self.authorName = authorName
        self.createdAt = createdAt
    }
}

/// Why a task scan is incomplete. Project issues carry the project code, task issues the
/// task key (`CODE-number`).
public enum ScanIssue: Sendable, Hashable {
    /// The project list failed, so no project was read.
    case projectsFailed
    /// The project list was longer than the page limit.
    case projectLimit
    /// A page of the project's changed tasks failed. Pages before it are kept.
    case postsFailed(String)
    /// Five pages of changes and still more inside the window.
    case postLimit(String)
    /// The comment read failed, so the task has no comments and no body.
    case commentsFailed(String)
    /// The 20 newest comments were all inside the window and more exist.
    case commentLimit(String)
    /// The body read of a new task failed.
    case postFailed(String)
}

/// The result of one task scan.
public struct TaskScan: Sendable, Hashable {
    /// Newest change first.
    public let tasks: [TaskChange]
    /// Newest first.
    public let others: [NewTaskElsewhere]
    /// Projects in the project list.
    public let projectCount: Int
    public let issues: [ScanIssue]
    /// The scan window is `since...checkedAt`.
    public let since: Date
    public let checkedAt: Date

    public var isComplete: Bool { issues.isEmpty }

    public init(tasks: [TaskChange], others: [NewTaskElsewhere], projectCount: Int, issues: [ScanIssue], since: Date, checkedAt: Date) {
        self.tasks = tasks
        self.others = others
        self.projectCount = projectCount
        self.issues = issues
        self.since = since
        self.checkedAt = checkedAt
    }
}
