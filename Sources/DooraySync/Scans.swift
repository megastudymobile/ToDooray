// Author: JunyoungJung · 2026-12-02
import Foundation

// 브리핑 수집이 돌려주는 값. `DoorayClient.scanMessenger`와 `scanTaskChanges`가 만든다.
// 공개 이니셜라이저는 다른 타깃이 이 값으로 규칙 테스트를 쓸 수 있게 둔다.

// MARK: - 메신저

/// 수집 범위 안의 메신저 메시지 하나. 봇 메시지는 급한 단어(`ChatMessage.urgentWords`)가
/// 들어 있을 때만 나온다.
public struct ChatMessage: Sendable, Hashable {
    public enum RoomKind: String, Sendable, Hashable {
        /// 1:1 방. API의 `type`은 `direct`다.
        case direct
        /// 그룹 방. API의 `type`은 `private`다.
        case group
        case other
    }

    public enum Sender: Sendable, Hashable {
        /// 멤버 조회에 실패하면 `name`은 비어 있다.
        case member(name: String, isMe: Bool)
        /// `type`이 `member`가 아닌 모든 보낸 사람. 보낸 사람이 없는 메시지도 여기에 든다.
        case bot
    }

    /// 봇 메시지는 텍스트에 이 중 하나가 있을 때만 남긴다. 대소문자를 구분한다.
    public static let urgentWords = ["장애", "긴급", "서비스 중단", "오류 발생", "incident", "critical"]

    public let roomID: String
    public let id: String
    public let sentAt: Date
    public let roomKind: RoomKind
    /// 1:1 방은 자주 비어 있다. 최대 100자.
    public let roomTitle: String
    public let sender: Sender
    /// 보낸 그대로, 최대 950자.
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

/// 메신저 수집 한 번의 결과. 끝까지 읽지 못한 방은 `faults`, `gaps`, `unidentified` 중 하나에
/// 세고 `checked`에서 빼므로, 다음 수집이 같은 하한부터 다시 읽는다.
public struct MessengerScan: Sendable, Hashable {
    /// 방은 마지막 변경이 최근인 순, 방마다 메시지는 오래된 순.
    public let messages: [ChatMessage]
    /// 수집의 `now`까지 끝까지 읽은 방. 키는 방 ID다. 다음 수집에 `since`로 다시
    /// 넘긴다.
    public let checked: [String: Date]
    /// 채널 목록에 있는 열린 방의 수. 보관됨, 숨김, 비정상 방은 세지 않는다.
    public let roomCount: Int
    /// 실패한 메시지 읽기의 수. 401과 취소는 세지 않고 throw한다.
    public let faults: Int
    /// 최신 메시지 50개가 모두 범위 안에 있던 방과, `sentAt`을 읽을 수 없는 메시지가 있던 방.
    /// 더 오래된 메시지가 빠졌을 수 있다.
    public let gaps: Int
    /// 내가 어느 멤버인지 알려 주지 않은 방. 이 방의 메시지는 뺀다.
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

// MARK: - 업무

/// 업무가 나와 관련된 방식. 그룹을 통한 참여도 센다.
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
    /// 멤버 조회에 실패하면 비어 있다.
    public let authorName: String
    public let isMine: Bool
    /// 평문, 최대 500자.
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

/// 수집 범위 안에서 바뀐, 나와 관련된 업무.
public struct TaskChange: Sendable, Hashable, Identifiable {
    public let id: String
    public let projectID: String
    public let projectCode: String
    public let number: Int
    /// 최대 200자.
    public let subject: String
    public let roles: Set<TaskRole>
    public let authorName: String
    /// 범위 안에서 만들어졌다.
    public let isNew: Bool
    public let updatedAt: Date
    /// 없거나 읽을 수 없으면 nil.
    public let dueDate: Date?
    /// 업무 전체의 워크플로 이름, 최대 50자.
    public let workflowName: String
    public let closed: Bool
    /// 본문 앞부분의 평문, 최대 700자. 새 업무에만 있고,
    /// 나머지 업무와 읽기에 실패했을 때는 nil이다.
    public let body: String?
    /// 범위 안의 댓글, 오래된 순. 최신 20개까지만 읽는다.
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

/// 내 프로젝트에서 범위 안에 만들어졌지만 나와 관련 없는 업무. 대화 요약에만
/// 쓴다.
public struct NewTaskElsewhere: Sendable, Hashable, Identifiable {
    public let id: String
    public let projectCode: String
    public let number: Int
    /// 최대 150자.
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

/// 업무 수집이 덜 된 이유. 프로젝트 이슈에는 프로젝트 코드가, 업무 이슈에는 업무 키
/// (`CODE-number`)가 들어 있다.
public enum ScanIssue: Sendable, Hashable {
    /// 프로젝트 목록을 읽지 못해 어느 프로젝트도 읽지 않았다.
    case projectsFailed
    /// 프로젝트 목록이 페이지 한도보다 길었다.
    case projectLimit
    /// 프로젝트의 바뀐 업무 페이지 하나를 읽지 못했다. 그 앞의 페이지는 남긴다.
    case postsFailed(String)
    /// 바뀐 업무를 다섯 페이지 읽었는데도 범위 안에 더 남았다.
    case postLimit(String)
    /// 댓글을 읽지 못해 이 업무에는 댓글도 본문도 없다.
    case commentsFailed(String)
    /// 최신 댓글 20개가 모두 범위 안이었고 더 있다.
    case commentLimit(String)
    /// 새 업무의 본문을 읽지 못했다.
    case postFailed(String)
}

/// 업무 수집 한 번의 결과.
public struct TaskScan: Sendable, Hashable {
    /// 최근에 바뀐 순.
    public let tasks: [TaskChange]
    /// 최신순.
    public let others: [NewTaskElsewhere]
    /// 프로젝트 목록에 있는 프로젝트의 수.
    public let projectCount: Int
    public let issues: [ScanIssue]
    /// 수집 범위는 `since...checkedAt`이다.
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
