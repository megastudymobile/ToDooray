// Author: JunyoungJung · 2026-12-02
import Foundation

/// 브리핑 항목이 온 곳.
public enum Source: String, CaseIterable, Codable, CodingKeyRepresentable, Sendable {
    case slack, chat, mail, task
}

/// 브리핑을 쓴 명령줄 AI.
public enum RunnerName: String, CaseIterable, Codable, CodingKeyRepresentable, Sendable {
    case claude, codex
}

/// AI 실행 한 번의 답. 앱이 검사를 마친 뒤의 값이다.
public struct Briefing: Codable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// 새 항목 몇 개. 도착하자마자 낸다.
        case realtime
        /// 이전 업무 종료 이후의 모든 것. 업무 시간 일정에 맞춰 낸다.
        case full
    }

    public let id: UUID
    public let kind: Kind
    public let createdAt: Date
    public let runner: RunnerName
    public let todos: [Todo]
    /// 이미 처리된 항목. 전체 브리핑에만 있다.
    public let handled: [Handled]
    /// 대화 요약. 전체 브리핑에만 있다.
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

/// 아직 내가 해야 할 일. 할 일 하나로 합친 항목은 참조를 모두 남긴다.
public struct Todo: Hashable, Identifiable, Sendable {
    /// 비어 있지 않다. 참조가 확인 지점이자 링크의 출처다.
    public let refs: [ItemRef]
    public let title: String
    public let nextAction: String
    /// 원문에 적힌 기한을 적힌 그대로 둔 글. 화면에 이대로 보인다. 적혀 있을 때만 채우고
    /// 추정하지 않는다. 예: `12/7(월)`, `내일 오전`.
    public let due: String?
    /// 이 시각부터 기한 지남이다. `due`가 달력의 날짜를 분명히 가리킬 때만 있다. 날짜만 적힌
    /// 기한은 그다음 날 0시다. 이 값이 없는 예전 파일도 읽는다.
    public let dueAt: Date?
    /// 항목이 있는 프로젝트, 대화방, 채널.
    public let place: String
    public let receivedAt: Date

    public var id: ItemRef { refs[0] }

    /// `refs`가 비어 있으면 nil.
    public init?(
        refs: [ItemRef], title: String, nextAction: String, due: String? = nil, dueAt: Date? = nil,
        place: String, receivedAt: Date
    ) {
        guard !refs.isEmpty else { return nil }
        self.refs = refs
        self.title = title
        self.nextAction = nextAction
        self.due = due
        self.dueAt = dueAt
        self.place = place
        self.receivedAt = receivedAt
    }
}

extension Todo: Codable {
    private enum CodingKeys: String, CodingKey {
        case refs, title, nextAction, due, dueAt, place, receivedAt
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
        self.dueAt = try container.decodeIfPresent(Date.self, forKey: .dueAt)
        self.place = try container.decode(String.self, forKey: .place)
        self.receivedAt = try container.decode(Date.self, forKey: .receivedAt)
    }
}

/// 나를 필요로 했지만 이미 처리된 항목과, AI가 그렇게 판단한 근거.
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

/// 할 일이 없는 대화 하나의 요약.
public struct Digest: Codable, Hashable, Sendable {
    public let source: Source
    public let place: String
    public let text: String
    /// 요약의 근거인 항목. 앞의 것이 그 대화를 여는 원문이다. 메일과 이 값이 생기기 전에
    /// 저장한 요약은 빈 목록이다.
    public let refs: [ItemRef]

    public init(source: Source, place: String, text: String, refs: [ItemRef] = []) {
        self.source = source
        self.place = place
        self.text = text
        self.refs = refs
    }

    private enum CodingKeys: String, CodingKey {
        case source, place, text, refs
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.source = try container.decode(Source.self, forKey: .source)
        self.place = try container.decode(String.self, forKey: .place)
        self.text = try container.decode(String.self, forKey: .text)
        // 원문 링크가 생기기 전의 기록 파일에는 refs가 없다.
        self.refs = try container.decodeIfPresent([ItemRef].self, forKey: .refs) ?? []
    }
}

/// 실행이 무엇을 봤는지. 짧은 브리핑을 완전한 브리핑으로 착각하지 않게 한다.
public struct Coverage: Hashable, Sendable {
    /// 출처별로 읽은 항목 수.
    public let checked: [Source: Int]
    /// 전혀 읽지 못한 출처와 보여 줄 이유.
    public let unavailable: [Source: String]
    /// 페이지 한도에서 잘린 방처럼 일부만 읽은 범위.
    public let partial: [String]
    /// 판단 규칙이 없었다면 할 일이었을 건을 규칙으로 뺀 것. 전체 브리핑에만 있다. 숨기지 않고 알린다.
    public let excluded: [RuleExclusion]
    /// 이 브리핑이 메모리에 보탠 것. 전체 브리핑이 제안했을 때만 있다.
    public let memory: MemoryNote?

    public init(
        checked: [Source: Int] = [:], unavailable: [Source: String] = [:], partial: [String] = [],
        excluded: [RuleExclusion] = [], memory: MemoryNote? = nil
    ) {
        self.checked = checked
        self.unavailable = unavailable
        self.partial = partial
        self.excluded = excluded
        self.memory = memory
    }

    /// 같은 확인 범위에 메모리에 보탠 것을 적은 것.
    public func with(memory note: MemoryNote?) -> Coverage {
        Coverage(checked: checked, unavailable: unavailable, partial: partial, excluded: excluded, memory: note)
    }
}

extension Coverage: Codable {
    private enum CodingKeys: String, CodingKey {
        case checked, unavailable, partial, excluded, memory
    }

    /// 메모리 전의 기록(`excluded`, `memory`가 없는 파일)도 읽는다.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        checked = try container.decode([Source: Int].self, forKey: .checked)
        unavailable = try container.decode([Source: String].self, forKey: .unavailable)
        partial = try container.decode([String].self, forKey: .partial)
        excluded = try container.decodeIfPresent([RuleExclusion].self, forKey: .excluded) ?? []
        memory = try container.decodeIfPresent(MemoryNote.self, forKey: .memory)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(checked, forKey: .checked)
        try container.encode(unavailable, forKey: .unavailable)
        try container.encode(partial, forKey: .partial)
        if !excluded.isEmpty { try container.encode(excluded, forKey: .excluded) }
        try container.encodeIfPresent(memory, forKey: .memory)
    }
}

/// 판단 규칙으로 뺀 건 하나. `판단 규칙 2로 제외: 사내 설문 참여 안내`로 보인다.
public struct RuleExclusion: Codable, Hashable, Sendable {
    /// 1부터 센 판단 규칙 번호.
    public let rule: Int
    public let summary: String

    public init(rule: Int, summary: String) {
        self.rule = rule
        self.summary = summary
    }
}

/// 전체 브리핑이 메모리에 보탠 결과. 확인 범위에 `메모리에 보탬: 사람 1 · 용어 1`처럼 보인다.
public struct MemoryNote: Codable, Hashable, Sendable {
    /// 종류별로 새로 적거나 보탠 항목 수.
    public let learned: [MemoryKind: Int]
    /// 이번에 새로 물은 확인 요청의 문장.
    public let asked: [String]
    /// 지금 쌓여 있는 확인 요청 수.
    public let waiting: Int
    /// 규칙에 맞지 않아 아무것도 보태지 않았으면 그 이유.
    public let refused: String?

    public init(learned: [MemoryKind: Int] = [:], asked: [String] = [], waiting: Int = 0, refused: String? = nil) {
        self.learned = learned
        self.asked = asked
        self.waiting = waiting
        self.refused = refused
    }

    public init(_ result: LearnResult) {
        self.init(learned: result.learned, asked: result.asked, waiting: result.waiting)
    }
}

/// 내가 브리핑 항목에 한 행동. 나중 행동이 이기므로 `undo`는 바로 앞의 행동을
/// 취소한다.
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
    /// 평평하게 저장한다: `{"action": "done", "ref": "task:801", "at": "…"}`.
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

/// 날짜 파일 하나에 든 모든 것. 일어난 순서대로 둔다.
public struct DayRecord: Hashable, Sendable {
    /// 예전 앱이 파일을 잘못 읽을 수 있을 때만 올린다.
    public static let formatVersion = 1

    public let day: LocalDay
    public var briefings: [Briefing]
    public var actions: [UserAction]

    public init(day: LocalDay, briefings: [Briefing] = [], actions: [UserAction] = []) {
        self.day = day
        self.briefings = briefings
        self.actions = actions
    }

    /// 그날 할 일로 알린 모든 항목. "이미 알림"은 여기서 계산하고
    /// 따로 저장하지 않는다.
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
