// Author: JunyoungJung · 2026-12-02
import Foundation

// 브리핑 수집. collect_dooray.py의 `chat`, `task` 모드를 옮겼다.
//
// `fetchOpenTasks`와 달리 수집은 전부 아니면 전무가 아니다. 401과 취소는 그대로 throw하지만,
// 방, 프로젝트, 업무 하나에서 난 다른 실패는 결과에 기록하고 나머지 수집을 이어 간다. 그래서
// 호출하는 쪽이 무엇을 읽지 못했는지 말할 수 있다.

extension DoorayClient {
    /// 열린 모든 방에서 방별 하한 이후에 온 새 메시지.
    ///
    /// - Parameters:
    ///   - since: 방마다의 하한. 보통 이전 수집의 `checked`다.
    ///   - defaultSince: `since`에 없는 방의 하한.
    ///   - now: 상한. 끝까지 읽은 방은 이 시각에 확인한 것으로 표시한다.
    ///
    /// 요청: 채널 목록 한 번, 하한 이후 바뀐 방마다 메시지 읽기 한 번에서 세 번(1개, 10개, 50개),
    /// 이름을 아직 모르는 보낸 사람마다 조회 한 번. 채널 목록을 읽지 못했거나 401이거나
    /// 취소됐을 때만 throw한다.
    public func scanMessenger(since: [String: Date], defaultSince: Date, now: Date) async throws(DoorayError) -> MessengerScan {
        let listed: [ChannelDTO] = try await one(.channels)
        var seen = Set<String>()
        let rooms = listed
            .compactMap(\.room)
            .filter { seen.insert($0.id).inserted }
            // 최근에 바뀐 방부터 읽어, 일부만 읽은 결과도 바쁜 방을 담게 한다.
            .sorted { ($0.updatedAt ?? .distantPast, $1.id) > ($1.updatedAt ?? .distantPast, $0.id) }

        let outcomes = try await boundedMap(rooms, width: policy.maxConcurrentRequests) {
            (room: Room) async throws(DoorayError) -> RoomOutcome in
            try await self.scanRoom(room, after: since[room.id] ?? defaultSince, now: now)
        }

        try await learnNames(of: outcomes.flatMap(\.picked).compactMap(\.senderID))

        var messages: [ChatMessage] = []
        var checked: [String: Date] = [:]
        var faults = 0, gaps = 0, unidentified = 0
        for (room, outcome) in zip(rooms, outcomes) {
            faults += outcome.faults
            gaps += outcome.gaps
            unidentified += outcome.unidentified
            if outcome.isChecked { checked[room.id] = now }
            for entry in outcome.picked.reversed() {
                let sender: ChatMessage.Sender = entry.senderID.map { .member(name: name(of: $0), isMe: entry.isMine) } ?? .bot
                messages.append(ChatMessage(
                    roomID: room.id,
                    id: entry.id,
                    sentAt: entry.sentAt,
                    roomKind: room.kind,
                    roomTitle: clipped(room.title, limit: 100),
                    sender: sender,
                    text: clipped(entry.text, limit: 950)
                ))
            }
        }
        return MessengerScan(
            messages: messages, checked: checked, roomCount: rooms.count,
            faults: faults, gaps: gaps, unidentified: unidentified
        )
    }

    /// 내 프로젝트에서 `since` 이후 바뀌었고 나와 관련된 업무와 그 최근 댓글, 그리고 나와
    /// 관련 없는 새 업무.
    ///
    /// 요청: 클라이언트마다 내 멤버 ID 한 번, 프로젝트 목록 페이지, 프로젝트마다 바뀐 업무 최대
    /// 다섯 페이지, 관련 업무마다 댓글 읽기 한 번과 새 업무면 본문 읽기 한 번, 이름을 아직 모르는
    /// 작성자마다 조회 한 번. 내 멤버 ID를 읽지 못했거나 401이거나 취소됐을 때만 throw한다.
    public func scanTaskChanges(since: Date, now: Date) async throws(DoorayError) -> TaskScan {
        let me = try await member()
        var issues: [ScanIssue] = []

        var projects: [ProjectDTO] = []
        switch await recoverable({ () async throws(DoorayError) -> (items: [ProjectDTO], truncated: Bool) in
            try await self.collectPages(.projects)
        }) {
        case .success(let listed):
            var seenProjects = Set<ProjectID>()
            projects = listed.items.filter { seenProjects.insert($0.id).inserted }
            if listed.truncated { issues.append(.projectLimit) }
        case .failure(let error):
            if error.endsScan { throw error }
            issues.append(.projectsFailed)
        }

        let updatedSince = Date.ISO8601FormatStyle(timeZoneSeparator: .colon, timeZone: policy.timeZone).format(since)
        let scanned = try await boundedMap(projects, width: policy.maxConcurrentRequests) {
            (project: ProjectDTO) async throws(DoorayError) -> ProjectOutcome in
            try await self.changedPosts(in: project, updatedSince: updatedSince, since: since)
        }

        var related: [(post: ChangedPostDTO, roles: Set<TaskRole>, updatedAt: Date)] = []
        var elsewhere: [(post: ChangedPostDTO, createdAt: Date)] = []
        var seenPosts = Set<String>()
        for outcome in scanned {
            if let issue = outcome.issue { issues.append(issue) }
            for post in outcome.posts where seenPosts.insert(post.id).inserted {
                guard let updatedAt = post.updatedAt, since <= updatedAt, updatedAt <= now else { continue }
                remember(post.people)
                let roles = post.roles(of: me)
                if !roles.isEmpty {
                    related.append((post, roles, updatedAt))
                } else if let createdAt = post.createdAt, createdAt >= since {
                    elsewhere.append((post, createdAt))
                }
            }
        }

        let details = try await boundedMap(related, width: policy.maxConcurrentRequests) {
            (item: (post: ChangedPostDTO, roles: Set<TaskRole>, updatedAt: Date)) async throws(DoorayError) -> TaskOutcome in
            try await self.details(of: item.post, since: since)
        }

        let commenters = details.flatMap(\.comments).compactMap { $0.creator?.member }
        remember(commenters)
        let authors = (related.map(\.post) + elsewhere.map(\.post)).compactMap { $0.from?.member }
        try await learnNames(of: (authors + commenters).compactMap(\.organizationMemberId))

        var tasks: [TaskChange] = []
        for ((post, roles, updatedAt), detail) in zip(related, details) {
            issues += detail.issues
            let comments = detail.comments.compactMap { comment -> TaskComment? in
                guard comment.type == "comment", let id = comment.id,
                      let createdAt = comment.createdAt, since <= createdAt, createdAt <= now else { return nil }
                let author = comment.creator?.member
                return TaskComment(
                    postID: post.id,
                    id: id,
                    createdAt: createdAt,
                    authorName: displayName(of: author),
                    isMine: author?.organizationMemberId == me,
                    text: plainText(comment.content ?? "", limit: 500)
                )
            }
            tasks.append(TaskChange(
                id: post.id,
                projectID: post.project.id,
                projectCode: post.project.code,
                number: post.number,
                subject: clipped(post.subject, limit: 200),
                roles: roles,
                authorName: post.from.map(authorName) ?? "",
                isNew: post.isNew(since: since),
                updatedAt: updatedAt,
                dueDate: post.dueDate,
                workflowName: clipped(post.workflowName ?? "", limit: 50),
                closed: post.closed,
                body: detail.body,
                // API는 최신순으로 준다.
                comments: comments.reversed()
            ))
        }

        let others = elsewhere.map { post, createdAt in
            NewTaskElsewhere(
                id: post.id,
                projectCode: post.project.code,
                number: post.number,
                subject: clipped(post.subject, limit: 150),
                authorName: post.from.map(authorName) ?? "",
                createdAt: createdAt
            )
        }
        return TaskScan(
            tasks: tasks.sorted { ($0.updatedAt, $1.id) > ($1.updatedAt, $0.id) },
            others: others.sorted { ($0.createdAt, $1.id) > ($1.createdAt, $0.id) },
            projectCount: projects.count,
            issues: issues,
            since: since,
            checkedAt: now
        )
    }

    // MARK: - 메신저 단계

    /// 방 하나를 읽는다. 더 오래된 메시지가 남아 있는 동안 1개, 10개, 50개 순으로 늘려 읽는다.
    /// collect_dooray.py의 `scan_room`과 똑같다.
    private func scanRoom(_ room: Room, after lower: Date, now: Date) async throws(DoorayError) -> RoomOutcome {
        // 하한 이후 바뀌지 않은 방에는 더 새로운 메시지가 있을 수 없다.
        if let updatedAt = room.updatedAt, updatedAt < lower { return RoomOutcome(isChecked: true) }

        guard var logs = try await recoverableLogs(room.id, size: 1) else { return RoomOutcome(faults: 1) }
        let inWindow = { (date: Date) in lower <= date && date <= now }
        let hasRecent = logs.entries.contains { $0.sentAt.map(inWindow) ?? false }
        let hasFuture = logs.entries.contains { ($0.sentAt ?? .distantPast) > now }
        let hasMalformed = logs.entries.contains { $0.sentAt == nil }
        if !hasRecent && !hasFuture && !hasMalformed { return RoomOutcome(isChecked: true) }

        var gaps = 0
        if logs.hasMore {
            for size in [10, 50] {
                guard let deeper = try await recoverableLogs(room.id, size: size) else { return RoomOutcome(faults: 1) }
                logs = deeper
                if !logs.hasMore || logs.reaches(before: lower) { break }
            }
            if logs.hasMore && !logs.reaches(before: lower) { gaps += 1 }
        }

        guard let me = room.me else { return RoomOutcome(gaps: gaps, unidentified: 1) }

        var picked: [PickedMessage] = []
        for entry in logs.entries {
            guard let sentAt = entry.sentAt, inWindow(sentAt), let id = entry.id,
                  let text = entry.text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            if entry.sender?.type == "member" {
                guard let sender = entry.sender?.member?.organizationMemberId else { continue }
                remember([entry.sender?.member].compactMap { $0 })
                picked.append(PickedMessage(id: id, sentAt: sentAt, text: text, senderID: sender, isMine: sender == me))
            } else if ChatMessage.isUrgent(text) {
                picked.append(PickedMessage(id: id, sentAt: sentAt, text: text, senderID: nil, isMine: false))
            }
        }
        if logs.entries.contains(where: { $0.sentAt == nil }) {
            return RoomOutcome(picked: picked, gaps: gaps + 1)
        }
        return RoomOutcome(picked: picked, gaps: gaps, isChecked: gaps == 0)
    }

    /// 이 방에만 영향을 주는 이유로 읽기에 실패하면 nil.
    private func recoverableLogs(_ room: String, size: Int) async throws(DoorayError) -> RoomLogs? {
        switch await recoverable({ () async throws(DoorayError) -> Envelope<[ChannelLogDTO]> in
            try await self.send(.channelLogs(room, size: size), page: nil)
        }) {
        case .success(let envelope):
            return RoomLogs(entries: envelope.result ?? [], hasMore: envelope.hasMore == true)
        case .failure(let error):
            if error.endsScan { throw error }
            return nil
        }
    }

    // MARK: - 업무 단계

    private static let maxChangedPostPages = 5
    private static let commentCount = 20

    /// 프로젝트의 바뀐 업무를 최신순으로 최대 다섯 페이지 읽는다. 페이지 하나가 실패하면 그
    /// 앞의 페이지는 남긴다.
    private func changedPosts(in project: ProjectDTO, updatedSince: String, since: Date) async throws(DoorayError) -> ProjectOutcome {
        var posts: [ChangedPostDTO] = []
        for index in 0..<Self.maxChangedPostPages {
            let page = Page(index: index, size: policy.pageSize)
            let envelope: Envelope<[ChangedPostDTO]>
            switch await recoverable({ () async throws(DoorayError) -> Envelope<[ChangedPostDTO]> in
                try await self.send(.changedPosts(project.id, updatedSince: updatedSince), page: page)
            }) {
            case .success(let read):
                envelope = read
            case .failure(let error):
                if error.endsScan { throw error }
                return ProjectOutcome(posts: posts, issue: .postsFailed(project.code))
            }
            let batch = envelope.result ?? []
            posts += batch
            // 서버는 날짜 단위로만 거르고 목록은 최신순이므로, `since` 전에서 끝나는 페이지가
            // 마지막으로 필요한 페이지다.
            let reachedOlder = batch.last?.updatedAt.map { $0 < since } ?? false
            if reachedOlder || isLastPage(batch.count, total: posts.count, envelope.totalCount) {
                return ProjectOutcome(posts: posts, issue: nil)
            }
        }
        return ProjectOutcome(posts: posts, issue: .postLimit(project.code))
    }

    /// 업무의 최신 댓글 20개와, 새 업무면 본문.
    private func details(of post: ChangedPostDTO, since: Date) async throws(DoorayError) -> TaskOutcome {
        let page = Page(index: 0, size: Self.commentCount)
        let comments: [CommentDTO]
        var issues: [ScanIssue] = []
        switch await recoverable({ () async throws(DoorayError) -> Envelope<[CommentDTO]> in
            try await self.send(.comments(post.project.id, postID: post.id), page: page)
        }) {
        case .success(let envelope):
            comments = envelope.result ?? []
            let allInWindow = comments.allSatisfy { ($0.createdAt.map { $0 >= since }) ?? false }
            if let totalCount = envelope.totalCount, totalCount > comments.count, !comments.isEmpty, allInWindow {
                issues.append(.commentLimit(post.key))
            }
        case .failure(let error):
            if error.endsScan { throw error }
            // collect_dooray.py처럼 댓글을 읽지 못하면 본문도 읽지 않는다.
            return TaskOutcome(comments: [], body: nil, issues: [.commentsFailed(post.key)])
        }

        guard post.isNew(since: since) else { return TaskOutcome(comments: comments, body: nil, issues: issues) }
        switch await recoverable({ () async throws(DoorayError) -> PostDetailDTO in
            try await self.one(.post(post.project.id, postID: post.id))
        }) {
        case .success(let detail):
            return TaskOutcome(comments: comments, body: plainText(detail.content ?? "", limit: 700), issues: issues)
        case .failure(let error):
            if error.endsScan { throw error }
            return TaskOutcome(comments: comments, body: nil, issues: issues + [.postFailed(post.key)])
        }
    }

    // MARK: - 이름

    /// 이름을 아직 모르는 멤버 ID를 하나에 한 번씩, 네 개씩 동시에 조회한다. 실패한 조회는
    /// 이름을 비워 두고 다음 수집에서 다시 시도한다.
    private func learnNames(of ids: [MemberID]) async throws(DoorayError) {
        let missing = Set(ids).subtracting(memberNames.keys).sorted()
        let names = try await boundedMap(missing, width: policy.maxConcurrentRequests) {
            (id: MemberID) async throws(DoorayError) -> String? in
            try await self.lookUpName(id)
        }
        for (id, name) in zip(missing, names) {
            if let name { memberNames[id] = name }
        }
    }

    private func lookUpName(_ id: MemberID) async throws(DoorayError) -> String? {
        switch await recoverable({ () async throws(DoorayError) -> MemberNameDTO in try await self.one(.member(id)) }) {
        case .success(let member):
            return clipped(member.name ?? "", limit: 100)
        case .failure(let error):
            if error.endsScan { throw error }
            return nil
        }
    }

    /// 응답에 함께 온 이름을 저장해, 따로 조회하지 않아도 되게 한다.
    private func remember(_ people: [PersonDTO]) {
        for person in people {
            if let id = person.organizationMemberId, let name = person.name, !name.isEmpty {
                memberNames[id] = clipped(name, limit: 100)
            }
        }
    }

    private func name(of id: MemberID) -> String {
        memberNames[id] ?? ""
    }

    private func displayName(of person: PersonDTO?) -> String {
        if let name = person?.name, !name.isEmpty { return clipped(name, limit: 100) }
        return person?.organizationMemberId.map(name(of:)) ?? ""
    }

    private func authorName(_ user: PostUserDTO) -> String {
        if let member = user.member { return displayName(of: member) }
        return clipped(user.emailName ?? "", limit: 100)
    }

    /// 읽기 하나를 실행하고, 실패를 throw하지 않고 돌려준다.
    private func recoverable<Output>(
        _ operation: () async throws(DoorayError) -> Output
    ) async -> Result<Output, DoorayError> {
        do {
            return .success(try await operation())
        } catch {
            return .failure(error)
        }
    }
}

extension DoorayError {
    /// 기록하지 않고 수집을 끝내는 실패. 토큰이 틀렸거나 호출한 쪽이
    /// 포기했다.
    var endsScan: Bool { self == .unauthorized || self == .cancelled }
}

extension ChangedPostDTO {
    func isNew(since: Date) -> Bool {
        createdAt.map { $0 >= since } ?? false
    }
}

// MARK: - 중간 결과

private struct RoomLogs {
    let entries: [ChannelLogDTO]
    let hasMore: Bool

    /// `lower`보다 오래된 메시지가 있어 범위를 다 덮었으면 true.
    func reaches(before lower: Date) -> Bool {
        entries.contains { ($0.sentAt ?? .distantFuture) < lower }
    }
}

/// 보낸 사람 이름을 알기 전, 방에서 남긴 메시지.
struct PickedMessage: Sendable {
    let id: String
    let sentAt: Date
    let text: String
    /// 봇이면 nil.
    let senderID: MemberID?
    let isMine: Bool
}

struct RoomOutcome: Sendable {
    /// API가 주는 대로 최신순.
    var picked: [PickedMessage] = []
    var faults = 0
    var gaps = 0
    var unidentified = 0
    var isChecked = false
}

struct ProjectOutcome: Sendable {
    let posts: [ChangedPostDTO]
    let issue: ScanIssue?
}

struct TaskOutcome: Sendable {
    let comments: [CommentDTO]
    let body: String?
    let issues: [ScanIssue]
}
