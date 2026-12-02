// Author: JunyoungJung · 2026-12-02
import DooraySync
import Foundation

/// 대기 중인 요청이 있는 동안 모아 두는 수집 결과. 실행 하나의 입력이 된다.
///
/// 규칙에 걸린 요청이 하나도 없으면 감시기가 버퍼를 비운다. 그래서 AI는 첫 요청이 걸린 확인부터
/// 실행 시작까지 들어온 두레이 항목만 본다(`Prompts/realtime.md`의 "감지한 뒤에 들어온 항목").
/// 메모리에만 있고 저장하지 않는다.
struct WatchBuffer: Sendable {
    // MARK: 메신저

    /// 메신저를 한 번이라도 확인했는지. 확인하지 않았으면 입력의 `messenger`가 null이다.
    private(set) var messengerPolled = false
    private var messages: [ItemRef: ChatMessage] = [:]
    private var checkedRooms: [String: Date] = [:]
    private var roomCount = 0
    /// 마지막 확인의 값. 실패한 방은 다음 확인에서 다시 읽으므로 앞선 확인의 실패는 더하지 않는다.
    private var faults = 0
    private var unidentified = 0
    /// 확인마다 더한다. 앞부분을 놓친 방의 메시지는 다시 읽지 않는다.
    private var gaps = 0

    // MARK: 업무

    private(set) var tasksPolled = false
    private var tasks: [String: TaskChange] = [:]
    private var others: [String: NewTaskElsewhere] = [:]
    private var projectCount = 0
    /// 다시 읽어도 같은 이슈(한도). 확인마다 모은다.
    private var lastingIssues: [ScanIssue] = []
    /// 다음 확인에서 다시 읽는 이슈(조회 실패). 마지막 확인의 것만 둔다.
    private var retriedIssues: [ScanIssue] = []
    private var taskSince: Date?
    private var taskCheckedAt: Date?

    // MARK: 메일

    private(set) var mailPolled = false
    private var mails: [ItemRef: MailMessage] = [:]
    private var mailUIDValidity = ""
    /// 확인마다 모은다. 한 번이라도 다 보지 못했으면 false.
    private var mailComplete = true
    private var mailSince: Date?
    private var mailCheckedAt: Date?

    var isEmpty: Bool { !messengerPolled && !tasksPolled && !mailPolled }
    var messageCount: Int { messages.count }
    var taskCount: Int { tasks.count }

    mutating func add(_ scan: MessengerScan) {
        messengerPolled = true
        for message in scan.messages {
            messages[.chat(roomID: message.roomID, messageID: message.id)] = message
        }
        checkedRooms.merge(scan.checked) { max($0, $1) }
        roomCount = scan.roomCount
        faults = scan.faults
        unidentified = scan.unidentified
        gaps += scan.gaps
    }

    mutating func add(_ scan: TaskScan) {
        tasksPolled = true
        for task in scan.tasks {
            tasks[task.id] = tasks[task.id].map { $0.merged(with: task) } ?? task
        }
        for other in scan.others {
            others[other.id] = other
        }
        projectCount = scan.projectCount
        for issue in scan.issues where !issue.isRetried && !lastingIssues.contains(issue) {
            lastingIssues.append(issue)
        }
        retriedIssues = scan.issues.filter(\.isRetried)
        taskSince = min(taskSince ?? scan.since, scan.since)
        taskCheckedAt = max(taskCheckedAt ?? scan.checkedAt, scan.checkedAt)
    }

    mutating func add(_ scan: MailScan) {
        mailPolled = true
        for message in scan.messages {
            let ref = ItemRef.mail(uidValidity: message.uidValidity, uid: message.uid)
            // 앞서 본문까지 읽은 메일을 목록 정보만으로 덮지 않는다.
            mails[ref] = message.body == nil ? message.with(body: mails[ref]?.body) : message
        }
        mailUIDValidity = scan.uidValidity
        mailComplete = mailComplete && scan.complete
        mailSince = min(mailSince ?? scan.since, scan.since)
        mailCheckedAt = max(mailCheckedAt ?? scan.checkedAt, scan.checkedAt)
    }

    /// 실패한 실행의 버퍼(`self`)에 그 뒤에 모은 버퍼를 더한다. 다음 실행이 둘을 함께 본다.
    func merged(with newer: WatchBuffer) -> WatchBuffer {
        var result = self
        if newer.messengerPolled {
            result.messengerPolled = true
            result.messages.merge(newer.messages) { _, new in new }
            result.checkedRooms.merge(newer.checkedRooms) { max($0, $1) }
            result.roomCount = newer.roomCount
            result.faults = newer.faults
            result.unidentified = newer.unidentified
            result.gaps += newer.gaps
        }
        if newer.tasksPolled {
            result.tasksPolled = true
            for task in newer.tasks.values {
                result.tasks[task.id] = result.tasks[task.id].map { $0.merged(with: task) } ?? task
            }
            result.others.merge(newer.others) { _, new in new }
            result.projectCount = newer.projectCount
            for issue in newer.lastingIssues where !result.lastingIssues.contains(issue) {
                result.lastingIssues.append(issue)
            }
            result.retriedIssues = newer.retriedIssues
            result.taskSince = [result.taskSince, newer.taskSince].compactMap { $0 }.min()
            result.taskCheckedAt = [result.taskCheckedAt, newer.taskCheckedAt].compactMap { $0 }.max()
        }
        if newer.mailPolled, let since = newer.mailSince, let checkedAt = newer.mailCheckedAt {
            result.add(MailScan(
                uidValidity: newer.mailUIDValidity, messages: Array(newer.mails.values),
                complete: newer.mailComplete, since: since, checkedAt: checkedAt
            ))
        }
        return result
    }

    /// 입력의 메신저 부분. 수집과 같이 최근에 바뀐 방부터, 방 안은 오래된 순이다.
    func messengerScan() -> MessengerScan? {
        guard messengerPolled else { return nil }
        let latestInRoom = Dictionary(grouping: messages.values, by: \.roomID).mapValues { $0.map(\.sentAt).max() ?? .distantPast }
        let ordered = messages.values.sorted { left, right in
            if left.roomID != right.roomID {
                let leftLatest = latestInRoom[left.roomID] ?? .distantPast
                let rightLatest = latestInRoom[right.roomID] ?? .distantPast
                return (leftLatest, left.roomID) > (rightLatest, right.roomID)
            }
            return (left.sentAt, left.id) < (right.sentAt, right.id)
        }
        return MessengerScan(
            messages: ordered, checked: checkedRooms, roomCount: roomCount,
            faults: faults, gaps: gaps, unidentified: unidentified
        )
    }

    /// 입력의 업무 부분. 수집과 같이 최근에 바뀐 순이다.
    func taskScan() -> TaskScan? {
        guard tasksPolled, let taskSince, let taskCheckedAt else { return nil }
        return TaskScan(
            tasks: tasks.values.sorted { ($0.updatedAt, $1.id) > ($1.updatedAt, $0.id) },
            others: others.values.sorted { ($0.createdAt, $1.id) > ($1.createdAt, $0.id) },
            projectCount: projectCount,
            issues: lastingIssues + retriedIssues,
            since: taskSince,
            checkedAt: taskCheckedAt
        )
    }
}

extension WatchBuffer {
    /// 입력의 메일 부분. 최근에 받은 순이다.
    func mailScan() -> MailScan? {
        guard mailPolled, let mailSince, let mailCheckedAt else { return nil }
        return MailScan(
            uidValidity: mailUIDValidity,
            messages: mails.values.sorted { ($0.receivedAt, UInt32($0.uid) ?? 0) > ($1.receivedAt, UInt32($1.uid) ?? 0) },
            complete: mailComplete,
            since: mailSince,
            checkedAt: mailCheckedAt
        )
    }
}

extension ScanIssue {
    /// 다음 확인에서 다시 읽을 수 있는 실패. 이런 이슈가 있으면 업무 커서를 옮기지 않는다. 한도
    /// 이슈는 다시 읽어도 같으므로 커서를 옮긴다.
    var isRetried: Bool {
        switch self {
        case .projectsFailed, .postsFailed, .commentsFailed, .postFailed: true
        case .projectLimit, .postLimit, .commentLimit: false
        }
    }
}

extension TaskChange {
    /// 같은 업무를 두 번 읽었을 때. 업무 값은 새로 읽은 것을 쓰고, 댓글은 둘을 합친다.
    func merged(with newer: TaskChange) -> TaskChange {
        var comments = Dictionary(self.comments.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
        for comment in newer.comments { comments[comment.id] = comment }
        return TaskChange(
            id: newer.id, projectID: newer.projectID, projectCode: newer.projectCode, number: newer.number,
            subject: newer.subject, roles: newer.roles, authorName: newer.authorName,
            isNew: isNew || newer.isNew, updatedAt: max(updatedAt, newer.updatedAt), dueDate: newer.dueDate,
            workflowName: newer.workflowName, closed: newer.closed, body: newer.body ?? body,
            comments: comments.values.sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
        )
    }
}
