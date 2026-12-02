// Author: JunyoungJung · 2026-12-02
import Foundation

// The briefing scans, ported from collect_dooray.py's `chat` and `task` modes.
//
// Unlike `fetchOpenTasks`, a scan is not all or nothing. 401 and cancellation still throw;
// every other failure of one room, project or task is recorded in the result and the rest
// of the scan goes on, so the caller can say what it could not read.

extension DoorayClient {
    /// New messages in every open room since that room's lower bound.
    ///
    /// - Parameters:
    ///   - since: Each room's lower bound, usually the `checked` of the previous scan.
    ///   - defaultSince: The lower bound of a room missing from `since`.
    ///   - now: The upper bound. Rooms read completely are marked checked at this instant.
    ///
    /// Requests: one channel list, one to three log reads (1, 10, then 50 messages) per room
    /// that changed since its lower bound, and one lookup per sender whose name is not yet
    /// known. Throws only when the channel list fails, on 401, or when cancelled.
    public func scanMessenger(since: [String: Date], defaultSince: Date, now: Date) async throws(DoorayError) -> MessengerScan {
        let listed: [ChannelDTO] = try await one(.channels)
        var seen = Set<String>()
        let rooms = listed
            .compactMap(\.room)
            .filter { seen.insert($0.id).inserted }
            // The most recently changed rooms first, so a partial result covers the busy ones.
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

    /// Tasks in my projects that changed since `since` and involve me, with their recent
    /// comments, plus new tasks that do not involve me.
    ///
    /// Requests: my member id once per client, the project list pages, up to five pages of
    /// changed tasks per project, then per related task one comment read and, for a new
    /// task, one body read, and one lookup per author whose name is not yet known. Throws
    /// only when my member id cannot be read, on 401, or when cancelled.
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
                // The API returns the newest first.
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

    // MARK: - Messenger steps

    /// One room, read with 1, then 10, then 50 messages while older ones remain, exactly as
    /// collect_dooray.py's `scan_room`.
    private func scanRoom(_ room: Room, after lower: Date, now: Date) async throws(DoorayError) -> RoomOutcome {
        // A room unchanged since its lower bound cannot hold a newer message.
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

    /// nil when the read failed for a reason that only affects this room.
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

    // MARK: - Task steps

    private static let maxChangedPostPages = 5
    private static let commentCount = 20

    /// Up to five pages of the project's changes, newest first. A failed page keeps the
    /// pages before it.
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
            // The server filters by day only, and the list is newest first, so a page that
            // ends before `since` is the last one needed.
            let reachedOlder = batch.last?.updatedAt.map { $0 < since } ?? false
            if reachedOlder || isLastPage(batch.count, total: posts.count, envelope.totalCount) {
                return ProjectOutcome(posts: posts, issue: nil)
            }
        }
        return ProjectOutcome(posts: posts, issue: .postLimit(project.code))
    }

    /// The task's 20 newest comments and, for a new task, its body.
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
            // As collect_dooray.py: without comments the body is not read either.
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

    // MARK: - Names

    /// Looks up every member id whose name is not known yet, each once, four at a time. A
    /// failed lookup leaves the name empty and is tried again by the next scan.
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

    /// Keeps the names a response carries, so they need no lookup.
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

    /// Runs one read and returns its failure instead of throwing it.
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
    /// Failures that end a scan instead of being recorded: the token is wrong, or the caller
    /// gave up.
    var endsScan: Bool { self == .unauthorized || self == .cancelled }
}

extension ChangedPostDTO {
    func isNew(since: Date) -> Bool {
        createdAt.map { $0 >= since } ?? false
    }
}

// MARK: - Intermediate results

private struct RoomLogs {
    let entries: [ChannelLogDTO]
    let hasMore: Bool

    /// True when some message is older than `lower`, so the window is covered.
    func reaches(before lower: Date) -> Bool {
        entries.contains { ($0.sentAt ?? .distantFuture) < lower }
    }
}

/// A message kept from a room, before sender names are known.
struct PickedMessage: Sendable {
    let id: String
    let sentAt: Date
    let text: String
    /// nil for a bot.
    let senderID: MemberID?
    let isMine: Bool
}

struct RoomOutcome: Sendable {
    /// Newest first, as the API returns them.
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
