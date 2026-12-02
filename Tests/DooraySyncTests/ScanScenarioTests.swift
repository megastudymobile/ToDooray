// Author: JunyoungJung · 2026-12-02
import Foundation
import Testing
@testable import DooraySync

/// The briefing scan scenarios: every fixtures/scenarios directory whose scenario.json has
/// a `scan` object. Each scan runs once and is compared with expected.json.
@Suite struct ScanScenarioTests {
    @Test(arguments: try Scenario.scans())
    func scan(_ scenario: Scenario) async throws {
        let harness = ScenarioHarness(scenario)
        let data = try Data(contentsOf: scenario.expectFile)
        if let expectedError = try JSONDecoder().decode(ExpectedFailure.self, from: data).error {
            let outcome = await harness.runScan()
            #expect(outcome.failure?.name == expectedError)
            return
        }
        let counts: RequestBudget

        switch try #require(scenario.scan) {
        case .messenger(let roomSince, let defaultSince):
            let expected = try JSONDecoder().decode(ExpectedMessengerScan.self, from: data)
            let result = try await harness.client.scanMessenger(since: roomSince, defaultSince: defaultSince, now: scenario.now)
            #expect(result.messages.map(MessageRow.init) == expected.messages)
            #expect(result.checked.keys.sorted() == expected.checked.sorted())
            #expect(result.checked.values.allSatisfy { $0 == scenario.now })
            #expect(result.roomCount == expected.roomCount)
            #expect(result.faults == expected.faults)
            #expect(result.gaps == expected.gaps)
            #expect(result.unidentified == expected.unidentified)
            #expect(result.isComplete == (expected.faults + expected.gaps + expected.unidentified == 0))
            counts = expected.budget

        case .taskChanges(let since):
            let expected = try JSONDecoder().decode(ExpectedTaskScan.self, from: data)
            let result = try await harness.client.scanTaskChanges(since: since, now: scenario.now)
            #expect(result.tasks.map(TaskRow.init) == expected.tasks)
            #expect(result.others.map(OtherRow.init) == expected.others)
            #expect(result.projectCount == expected.projectCount)
            #expect(result.issues.map(\.fixtureName) == expected.issues)
            #expect(result.isComplete == expected.issues.isEmpty)
            #expect(result.since == since)
            #expect(result.checkedAt == scenario.now)
            counts = expected.budget
        }

        for (path, count) in counts.requestCounts ?? [:] {
            #expect(await harness.transport.count(path: path) == count, "requests to \(path)")
        }
        if let total = counts.requestTotal {
            #expect(await harness.transport.requests.count == total, "requests in all")
        }
        #expect(await harness.transport.unmatched.isEmpty)
        #expect(await harness.transport.maxInFlight <= SyncPolicy.standard.maxConcurrentRequests)
    }
}

@Suite struct ScanBehaviorTests {
    @Test func senderNamesAreLookedUpOncePerClient() async throws {
        let harness = ScenarioHarness(try Scenario.named("messenger-basic"))
        let memberPaths = { () async -> Int in
            await harness.transport.requests.count { $0.url.path.hasPrefix("/common/v1/members/") }
        }
        let first = try await harness.runScan().get()
        #expect(await memberPaths() == 3)

        let second = try await harness.runScan().get()
        #expect(await memberPaths() == 3)
        #expect(second == first)
    }

    /// The request budget of docs/briefing-plan.md P5, checked against what the scans sent.
    @Test func scansStayInsideTheRequestBudget() async throws {
        let messenger = ScenarioHarness(try Scenario.named("messenger-basic"))
        guard case .messenger(let chat) = try await messenger.runScan().get() else { return }
        let chatPaths = await messenger.transport.requests.map(\.url.path)
        let logReads = chatPaths.filter { $0.hasSuffix("/logs") }
        let roomsRead = Set(logReads).count
        let chatLookups = chatPaths.filter { $0.hasPrefix("/common/v1/members/") }.count
        let senders = Set(chat.messages.compactMap { message -> String? in
            if case .member(let name, _) = message.sender { return name }
            return nil
        })
        // Archived and unchanged rooms cost nothing; a changed room costs one to three reads.
        #expect(chat.roomCount == 4 && roomsRead == 3)
        #expect(logReads.count <= 3 * roomsRead)
        #expect(chatLookups == senders.count)
        #expect(chatPaths.count == 1 + logReads.count + chatLookups)
        #expect(chatPaths.count == 9)

        let changed = ScenarioHarness(try Scenario.named("changed-tasks"))
        guard case .tasks(let scan) = try await changed.runScan().get() else { return }
        let taskPaths = await changed.transport.requests.map(\.url.path)
        let projectPages = taskPaths.count { $0 == "/project/v1/projects" }
        let postPages = taskPaths.count { $0.hasSuffix("/posts") }
        let perTask = taskPaths.count { $0.contains("/posts/") }
        let taskLookups = taskPaths.count { $0.hasPrefix("/common/v1/members/") && $0 != "/common/v1/members/me" }
        #expect(postPages <= 5 * scan.projectCount)
        #expect(perTask <= 2 * scan.tasks.count)
        #expect(taskPaths.count == 1 + projectPages + postPages + perTask + taskLookups)
        #expect(taskPaths.count == 10)
    }

    @Test func wrongTokenEndsBothScans() async throws {
        let messenger = ScenarioHarness(try Scenario.named("messenger-basic"), token: "wrong-token")
        #expect(await messenger.runScan().failure == .unauthorized)
        #expect(await messenger.transport.requests.count == 1)

        let tasks = ScenarioHarness(try Scenario.named("changed-tasks"), token: "wrong-token")
        #expect(await tasks.runScan().failure == .unauthorized)
        #expect(await tasks.transport.requests.count == 1)
    }

    @Test func cancelledScanThrowsCancelled() async throws {
        let harness = ScenarioHarness(try Scenario.named("messenger-basic"))
        let scan = Task { await harness.runScan() }
        scan.cancel()
        let outcome = await scan.value
        #expect(outcome.failure == .cancelled)
    }
}

extension ScenarioHarness {
    enum ScanOutcome: Equatable {
        case messenger(MessengerScan)
        case tasks(TaskScan)
    }

    /// Runs the scenario's `scan` once.
    func runScan() async -> Result<ScanOutcome, DoorayError> {
        do {
            switch scenario.scan {
            case .messenger(let roomSince, let defaultSince):
                return .success(.messenger(try await client.scanMessenger(since: roomSince, defaultSince: defaultSince, now: scenario.now)))
            case .taskChanges(let since):
                return .success(.tasks(try await client.scanTaskChanges(since: since, now: scenario.now)))
            case nil:
                Issue.record("\(scenario.name) has no scan")
                return .failure(.cancelled)
            }
        } catch {
            return .failure(error)
        }
    }
}

extension Result {
    var failure: Failure? {
        if case .failure(let error) = self { return error }
        return nil
    }
}

// MARK: - expected.json

struct ExpectedFailure: Decodable {
    let error: String?
}

struct RequestBudget: Decodable {
    let requestCounts: [String: Int]?
    let requestTotal: Int?
}

struct ExpectedMessengerScan: Decodable {
    let messages: [MessageRow]
    /// Room ids. Every checked room is checked at the scenario's `now`.
    let checked: [String]
    let roomCount: Int
    let faults: Int
    let gaps: Int
    let unidentified: Int
    let budget: RequestBudget

    private enum CodingKeys: String, CodingKey { case messages, checked, roomCount, faults, gaps, unidentified }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        messages = try container.decode([MessageRow].self, forKey: .messages)
        checked = try container.decode([String].self, forKey: .checked)
        roomCount = try container.decode(Int.self, forKey: .roomCount)
        faults = try container.decode(Int.self, forKey: .faults)
        gaps = try container.decode(Int.self, forKey: .gaps)
        unidentified = try container.decode(Int.self, forKey: .unidentified)
        budget = try RequestBudget(from: decoder)
    }
}

/// `sender` is `member:<name>`, `me:<name>` or `bot`.
struct MessageRow: Decodable, Equatable, CustomStringConvertible {
    let room: String
    let id: String
    @ISODate var sentAt: Date
    let roomKind: String
    let roomTitle: String
    let sender: String
    let text: String

    init(_ message: ChatMessage) {
        room = message.roomID
        id = message.id
        _sentAt = ISODate(wrappedValue: message.sentAt)
        roomKind = message.roomKind.rawValue
        roomTitle = message.roomTitle
        sender = switch message.sender {
        case .member(let name, let isMe): "\(isMe ? "me" : "member"):\(name)"
        case .bot: "bot"
        }
        text = message.text
    }

    var description: String { "\(room)/\(id) \(sender): \(text)" }
}

struct ExpectedTaskScan: Decodable {
    let tasks: [TaskRow]
    let others: [OtherRow]
    let projectCount: Int
    /// `ScanIssue.fixtureName` values, in order.
    let issues: [String]
    let budget: RequestBudget

    private enum CodingKeys: String, CodingKey { case tasks, others, projectCount, issues }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        tasks = try container.decode([TaskRow].self, forKey: .tasks)
        others = try container.decode([OtherRow].self, forKey: .others)
        projectCount = try container.decode(Int.self, forKey: .projectCount)
        issues = try container.decode([String].self, forKey: .issues)
        budget = try RequestBudget(from: decoder)
    }
}

struct TaskRow: Decodable, Equatable, CustomStringConvertible {
    let id: String
    let key: String
    let subject: String
    /// Sorted `TaskRole` raw values.
    let roles: [String]
    let author: String
    let isNew: Bool
    @ISODate var updatedAt: Date
    @OptionalISODate var dueDate: Date?
    let workflow: String
    let closed: Bool
    let body: String?
    let comments: [CommentRow]

    init(_ task: TaskChange) {
        id = task.id
        key = task.key
        subject = task.subject
        roles = task.roles.map(\.rawValue).sorted()
        author = task.authorName
        isNew = task.isNew
        _updatedAt = ISODate(wrappedValue: task.updatedAt)
        _dueDate = OptionalISODate(wrappedValue: task.dueDate)
        workflow = task.workflowName
        closed = task.closed
        body = task.body
        comments = task.comments.map(CommentRow.init)
    }

    var description: String { "\(key) \(roles) new=\(isNew) comments=\(comments.map(\.id))" }
}

struct CommentRow: Decodable, Equatable {
    let id: String
    @ISODate var createdAt: Date
    let author: String
    let isMine: Bool
    let text: String

    init(_ comment: TaskComment) {
        id = comment.id
        _createdAt = ISODate(wrappedValue: comment.createdAt)
        author = comment.authorName
        isMine = comment.isMine
        text = comment.text
    }
}

struct OtherRow: Decodable, Equatable {
    let id: String
    let key: String
    let subject: String
    let author: String
    @ISODate var createdAt: Date

    init(_ other: NewTaskElsewhere) {
        id = other.id
        key = other.key
        subject = other.subject
        author = other.authorName
        _createdAt = ISODate(wrappedValue: other.createdAt)
    }
}

extension ScanIssue {
    /// How expected.json writes the issue: the case name, then `:` and its argument.
    var fixtureName: String {
        switch self {
        case .projectsFailed: "projectsFailed"
        case .projectLimit: "projectLimit"
        case .postsFailed(let code): "postsFailed:\(code)"
        case .postLimit(let code): "postLimit:\(code)"
        case .commentsFailed(let key): "commentsFailed:\(key)"
        case .commentLimit(let key): "commentLimit:\(key)"
        case .postFailed(let key): "postFailed:\(key)"
        }
    }
}

/// An ISO 8601 string in expected.json, compared as an instant.
@propertyWrapper
struct ISODate: Decodable, Equatable {
    var wrappedValue: Date

    init(wrappedValue: Date) {
        self.wrappedValue = wrappedValue
    }

    init(from decoder: any Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let date = parseISO8601(text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: text))
        }
        wrappedValue = date
    }
}

@propertyWrapper
struct OptionalISODate: Decodable, Equatable {
    var wrappedValue: Date?

    init(wrappedValue: Date?) {
        self.wrappedValue = wrappedValue
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            wrappedValue = nil
            return
        }
        let text = try container.decode(String.self)
        guard let date = parseISO8601(text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: text))
        }
        wrappedValue = date
    }
}

extension KeyedDecodingContainer {
    /// A missing `dueDate` key reads as nil, like an explicit null.
    func decode(_ type: OptionalISODate.Type, forKey key: Key) throws -> OptionalISODate {
        try decodeIfPresent(type, forKey: key) ?? OptionalISODate(wrappedValue: nil)
    }
}
