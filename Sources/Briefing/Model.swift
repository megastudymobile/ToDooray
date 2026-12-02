// Author: JunyoungJung · 2026-12-02
import Foundation

/// Where a briefing item came from.
public enum Source: String, CaseIterable, Codable, CodingKeyRepresentable, Sendable {
    case slack, chat, mail, task
}

/// The command-line AI that wrote a briefing.
public enum RunnerName: String, CaseIterable, Codable, CodingKeyRepresentable, Sendable {
    case claude, codex
}

/// One AI run's answer, after the app has checked it.
public struct Briefing: Codable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// A few new items, right after they arrive.
        case realtime
        /// Everything since the previous work end, on the work-hours schedule.
        case full
    }

    public let id: UUID
    public let kind: Kind
    public let createdAt: Date
    public let runner: RunnerName
    public let todos: [Todo]
    /// Items already dealt with. Full briefings only.
    public let handled: [Handled]
    /// Conversation summaries. Full briefings only.
    public let digests: [Digest]
    public let coverage: Coverage

    public init(
        id: UUID = UUID(),
        kind: Kind,
        createdAt: Date,
        runner: RunnerName,
        todos: [Todo],
        handled: [Handled] = [],
        digests: [Digest] = [],
        coverage: Coverage
    ) {
        self.id = id
        self.kind = kind
        self.createdAt = createdAt
        self.runner = runner
        self.todos = todos
        self.handled = handled
        self.digests = digests
        self.coverage = coverage
    }
}

/// Something I still have to do. Items merged into one todo keep every reference.
public struct Todo: Hashable, Identifiable, Sendable {
    /// Never empty. The references are the checkpoint and the source of the link.
    public let refs: [ItemRef]
    public let title: String
    public let nextAction: String
    /// Only when the item states one. Never estimated.
    public let due: String?
    /// The project, room or channel the item lives in.
    public let place: String
    public let receivedAt: Date

    public var id: ItemRef { refs[0] }

    /// nil when `refs` is empty.
    public init?(refs: [ItemRef], title: String, nextAction: String, due: String? = nil, place: String, receivedAt: Date) {
        guard !refs.isEmpty else { return nil }
        self.refs = refs
        self.title = title
        self.nextAction = nextAction
        self.due = due
        self.place = place
        self.receivedAt = receivedAt
    }
}

extension Todo: Codable {
    private enum CodingKeys: String, CodingKey {
        case refs, title, nextAction, due, place, receivedAt
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let refs = try container.decode([ItemRef].self, forKey: .refs)
        guard !refs.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .refs, in: container, debugDescription: "A todo needs at least one reference")
        }
        self.refs = refs
        self.title = try container.decode(String.self, forKey: .title)
        self.nextAction = try container.decode(String.self, forKey: .nextAction)
        self.due = try container.decodeIfPresent(String.self, forKey: .due)
        self.place = try container.decode(String.self, forKey: .place)
        self.receivedAt = try container.decode(Date.self, forKey: .receivedAt)
    }
}

/// An item that needed me but has already been dealt with, and how the AI knows.
public struct Handled: Codable, Hashable, Sendable {
    public let refs: [ItemRef]
    public let summary: String
    public let evidence: String
    public let place: String

    public init(refs: [ItemRef], summary: String, evidence: String, place: String) {
        self.refs = refs
        self.summary = summary
        self.evidence = evidence
        self.place = place
    }
}

/// A summary of one conversation that holds no todo.
public struct Digest: Codable, Hashable, Sendable {
    public let source: Source
    public let place: String
    public let text: String

    public init(source: Source, place: String, text: String) {
        self.source = source
        self.place = place
        self.text = text
    }
}

/// What a run looked at, so a short briefing is never mistaken for a complete one.
public struct Coverage: Codable, Hashable, Sendable {
    /// Items read per source.
    public let checked: [Source: Int]
    /// Sources that could not be read at all, with the reason to show.
    public let unavailable: [Source: String]
    /// Ranges read only in part, such as a room cut off at its page limit.
    public let partial: [String]

    public init(checked: [Source: Int] = [:], unavailable: [Source: String] = [:], partial: [String] = []) {
        self.checked = checked
        self.unavailable = unavailable
        self.partial = partial
    }
}

/// Something I did to a briefing item. Later actions win, so `undo` cancels the action
/// before it.
public struct UserAction: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case done(ItemRef)
        case notTodo(ItemRef)
        case undo(ItemRef)
    }

    public let kind: Kind
    public let at: Date

    public init(_ kind: Kind, at: Date) {
        self.kind = kind
        self.at = at
    }

    public var ref: ItemRef {
        switch kind {
        case .done(let ref), .notTodo(let ref), .undo(let ref): ref
        }
    }
}

extension UserAction: Codable {
    /// Stored flat: `{"action": "done", "ref": "task:801", "at": "…"}`.
    private enum CodingKeys: String, CodingKey {
        case action, ref, at
    }

    private enum Name: String, Codable {
        case done, notTodo, undo
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let ref = try container.decode(ItemRef.self, forKey: .ref)
        switch try container.decode(Name.self, forKey: .action) {
        case .done: kind = .done(ref)
        case .notTodo: kind = .notTodo(ref)
        case .undo: kind = .undo(ref)
        }
        at = try container.decode(Date.self, forKey: .at)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        let name: Name = switch kind {
        case .done: .done
        case .notTodo: .notTodo
        case .undo: .undo
        }
        try container.encode(name, forKey: .action)
        try container.encode(ref, forKey: .ref)
        try container.encode(at, forKey: .at)
    }
}

/// Everything one day file holds, in the order it happened.
public struct DayRecord: Hashable, Sendable {
    /// Bumped only when an older app could misread the file.
    public static let formatVersion = 1

    public let day: LocalDay
    public var briefings: [Briefing]
    public var actions: [UserAction]

    public init(day: LocalDay, briefings: [Briefing] = [], actions: [UserAction] = []) {
        self.day = day
        self.briefings = briefings
        self.actions = actions
    }

    /// Every item reported as a todo that day. "Already reported" is computed from this,
    /// never stored on its own.
    public var reportedRefs: Set<ItemRef> {
        Set(briefings.flatMap(\.todos).flatMap(\.refs))
    }
}

extension DayRecord: Codable {
    private enum CodingKeys: String, CodingKey {
        case version, day, briefings, actions
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let version = try container.decode(Int.self, forKey: .version)
        guard version == Self.formatVersion else {
            throw DecodingError.dataCorruptedError(forKey: .version, in: container, debugDescription: "Unknown day file version \(version)")
        }
        day = try container.decode(LocalDay.self, forKey: .day)
        briefings = try container.decode([Briefing].self, forKey: .briefings)
        actions = try container.decode([UserAction].self, forKey: .actions)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.formatVersion, forKey: .version)
        try container.encode(day, forKey: .day)
        try container.encode(briefings, forKey: .briefings)
        try container.encode(actions, forKey: .actions)
    }
}
