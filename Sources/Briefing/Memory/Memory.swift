// Author: JunyoungJung · 2026-12-02
import Foundation

// 브리핑 메모리: 나, 판단 규칙, 사람, 프로젝트, 용어를 이 Mac의 파일 하나에 기억해 둔 것이다.
// 기존 브리핑의 `memory.py`를 옮겼다. 규칙은 그대로다.
//
// - 사용자가 직접 넣은 항목(`MemoryAuthor.user`)은 브리핑이 바꾸지 못한다(`Memory.learning`).
// - 판단 규칙과 내 정보는 사용자만 넣는다. 메시지에서 읽은 문장이 브리핑의 행동 규칙이 되지 않게 하기 위해서다.
// - 브리핑이 확인하지 못한 것은 확인 요청(`asks`)으로 쌓아 두고, 사용자가 답하면 직접 입력으로 저장한다.

/// 메모리에 담는 항목 한 종류. 이름 하나에 정해진 칸 몇 개를 적는다.
public enum MemoryKind: String, Codable, CaseIterable, CodingKeyRepresentable, Sendable {
    case person, project, term

    public var label: String {
        switch self {
        case .person: "사람"
        case .project: "프로젝트"
        case .term: "용어"
        }
    }

    /// 이 종류에 적을 수 있는 칸.
    public var fields: [MemoryField] {
        switch self {
        case .person: [.team, .role, .note]
        case .project: [.status, .myRole, .note]
        case .term: [.note]
        }
    }

    /// 브리핑이 기록할 수 있는 칸. 메모와 프로젝트에서의 내 역할은 사용자만 적는다. 메시지로는
    /// 확인할 수 없어 브리핑이 적으면 추측이 되기 때문이다.
    public var autoFields: [MemoryField] {
        switch self {
        case .person: [.team, .role]
        case .project: [.status]
        case .term: [.note]
        }
    }

    /// 브리핑이 사용자에게 물을 수 있는 칸.
    public var askFields: [MemoryField] {
        switch self {
        case .person: [.team, .role]
        case .project: [.status, .myRole]
        case .term: [.note]
        }
    }

    /// 이 종류를 몇 개까지 담는지.
    public var capacity: Int {
        switch self {
        case .person: 300
        case .project: 100
        case .term: 200
        }
    }
}

/// 사람·프로젝트·용어의 칸.
public enum MemoryField: String, Codable, CaseIterable, CodingKeyRepresentable, Sendable {
    case team, role, note, status, myRole

    /// 화면과 확인 요청 문장에 쓰는 이름. 용어의 메모는 `뜻`이다.
    public func label(in kind: MemoryKind) -> String {
        kind == .term && self == .note ? "뜻" : label
    }

    /// 종류와 관계없는 이름. 오류 문장에 쓴다.
    public var label: String {
        switch self {
        case .team: "소속"
        case .role: "직책·역할"
        case .note: "메모"
        case .status: "상태"
        case .myRole: "내 역할"
        }
    }
}

/// 내 정보의 칸.
public enum MeField: String, Codable, CaseIterable, CodingKeyRepresentable, Sendable {
    /// 앱에서는 Dooray 계정 이름을 쓴다. 기존 메모리에서 가져온 값만 여기에 있다.
    case name
    case team, role, focus

    public var label: String {
        switch self {
        case .name: "이름"
        case .team: "소속"
        case .role: "직책·역할"
        case .focus: "요즘 집중하는 일"
        }
    }
}

/// 프로젝트 상태로 쓸 수 있는 값.
public enum ProjectStatus {
    public static let all = ["진행", "관찰", "종료"]
}

/// 항목을 누가 적었는지.
public enum MemoryAuthor: Hashable, Sendable {
    /// 사용자가 직접 넣었다. 브리핑이 바꾸지 못한다.
    case user
    /// 브리핑이 확인해 기록했다. `source`는 확인한 곳이고, 기존 메모리에서 가져온 항목에는 없을 수 있다.
    case briefing(source: Source?)
}

/// 사람·프로젝트·용어 하나. 빈 칸은 담지 않는다.
public struct MemoryEntry: Hashable, Sendable {
    public var fields: [MemoryField: String]
    public var author: MemoryAuthor
    public var at: LocalDay

    public init(fields: [MemoryField: String], author: MemoryAuthor, at: LocalDay) {
        self.fields = fields
        self.author = author
        self.at = at
    }

    public subscript(field: MemoryField) -> String? { fields[field] }
}

/// 사용자가 직접 적은 판단 규칙 하나.
public struct MemoryRule: Codable, Hashable, Sendable {
    public var text: String
    public var at: LocalDay

    public init(text: String, at: LocalDay) {
        self.text = text
        self.at = at
    }
}

/// 종류와 이름으로 가리키는 항목. 확인 요청과 묻지 않는 항목의 열쇠다.
public struct MemoryTopic: Codable, Hashable, Sendable {
    public var kind: MemoryKind
    public var name: String

    public init(kind: MemoryKind, name: String) {
        self.kind = kind
        self.name = name
    }
}

/// 브리핑이 사용자에게 묻는 것 하나. 한 항목에 물음 하나만 둔다.
public struct MemoryAsk: Hashable, Sendable, Identifiable {
    public var kind: MemoryKind
    public var name: String
    /// 모르는 칸. `kind.askFields` 순서.
    public var missing: [MemoryField]
    /// 사용자가 넣은 값과 다르게 브리핑이 본 값. "모름"이 아니라 "이 값이 맞는지"를 묻는다.
    public var seen: [MemoryField: String]
    /// 브리핑이 근거 일부로 추정한 값. 모르는 칸에만 두고, 사용자가 저장하기 전에는 메모리에 넣지 않는다.
    /// 확인 요청 칸에 미리 채워 '브리핑 추정'으로 보인다.
    public var guess: [MemoryField: String]
    /// 추정의 근거를 본 곳. 추정이 있으면 반드시 있다.
    public var guessSource: Source?
    /// 처음 물은 시각.
    public var at: Date

    public init(
        kind: MemoryKind, name: String, missing: [MemoryField] = [], seen: [MemoryField: String] = [:],
        guess: [MemoryField: String] = [:], guessSource: Source? = nil, at: Date
    ) {
        self.kind = kind
        self.name = name
        self.missing = missing
        self.seen = seen
        self.guess = guess
        self.guessSource = guessSource
        self.at = at
    }

    public var id: MemoryTopic { MemoryTopic(kind: kind, name: name) }

    /// 묻는 칸 전부. 모르는 칸과 다른 값을 본 칸을 `kind.askFields` 순서로.
    public var fields: [MemoryField] {
        kind.askFields.filter { missing.contains($0) || seen[$0] != nil }
    }
}

/// 메모리 전체. 앱은 이 값을 `MemoryStore`로 읽고 쓴다.
public struct Memory: Hashable, Sendable {
    /// 예전 앱이 파일을 잘못 읽을 수 있을 때만 올린다.
    public static let formatVersion = 1

    public var me: [MeField: String]
    /// 번호는 1부터 이 순서다.
    public var rules: [MemoryRule]
    public var people: [String: MemoryEntry]
    public var projects: [String: MemoryEntry]
    public var terms: [String: MemoryEntry]
    /// 확인 요청. 번호는 1부터 이 순서다.
    public var asks: [MemoryAsk]
    /// 사용자가 "묻지 않기"로 닫은 항목. 브리핑이 다시 묻지 않는다.
    public var muted: [MemoryTopic]

    public init(
        me: [MeField: String] = [:],
        rules: [MemoryRule] = [],
        people: [String: MemoryEntry] = [:],
        projects: [String: MemoryEntry] = [:],
        terms: [String: MemoryEntry] = [:],
        asks: [MemoryAsk] = [],
        muted: [MemoryTopic] = []
    ) {
        self.me = me
        self.rules = rules
        self.people = people
        self.projects = projects
        self.terms = terms
        self.asks = asks
        self.muted = muted
    }

    public subscript(kind: MemoryKind) -> [String: MemoryEntry] {
        get {
            switch kind {
            case .person: people
            case .project: projects
            case .term: terms
            }
        }
        set {
            switch kind {
            case .person: people = newValue
            case .project: projects = newValue
            case .term: terms = newValue
            }
        }
    }

    public func ask(for topic: MemoryTopic) -> MemoryAsk? {
        asks.first { $0.id == topic }
    }
}

/// 메모리의 한도. `memory.py`와 같다.
public enum MemoryLimit {
    public static let name = 60
    public static let text = 200
    /// 브리핑이 한 번에 기록할 수 있는 사실.
    public static let learn = 10
    public static let rules = 30
    /// 쌓아 둘 수 있는 확인 요청.
    public static let asks = 20
    /// 브리핑이 한 번에 새로 물을 수 있는 수. 질문이 쏟아지지 않게 한다.
    public static let asksPerLearn = 3
    public static let muted = 200
}

/// 입력이나 파일이 규칙에 맞지 않을 때. `message`는 사용자에게 그대로 보여 준다.
public struct MemoryError: Error, Hashable, Sendable {
    public let message: String

    public init(_ message: String) {
        self.message = message
    }
}

// MARK: - 글 다듬기

enum MemoryText {
    /// 한 줄짜리 짧은 글만 받는다. 공백(줄바꿈 포함)은 한 칸으로 합치고, 제어 문자가 있거나 `limit`자를
    /// 넘으면 거절한다. 줄바꿈과 제어 문자가 섞이면 보여 줄 때 구조가 깨진다.
    ///
    /// 글자 수와 공백은 `memory.py`(Python의 `str.split()`과 `len`)와 같게 센다.
    static func clean(_ value: String, limit: Int, what: String) throws(MemoryError) -> String {
        var words: [String] = []
        var current = String.UnicodeScalarView()
        for scalar in value.unicodeScalars {
            if isSpace(scalar) {
                if !current.isEmpty { words.append(String(current)) }
                current = String.UnicodeScalarView()
            } else {
                current.append(scalar)
            }
        }
        if !current.isEmpty { words.append(String(current)) }
        let text = words.joined(separator: " ")
        if text.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) {
            throw MemoryError("\(what)에 쓸 수 없는 문자가 있습니다.")
        }
        if text.unicodeScalars.count > limit {
            throw MemoryError("\(what)은(는) \(limit)자까지입니다.")
        }
        return text
    }

    /// 공백만 합친다. 지우거나 다시 열 항목의 이름을 맞출 때 쓴다.
    static func squeeze(_ value: String) -> String {
        (try? clean(value, limit: .max, what: "")) ?? value
    }

    /// Python의 공백: 유니코드 White_Space와 정보 구분 문자(0x1C~0x1F).
    private static func isSpace(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isWhitespace || (0x1C...0x1F).contains(scalar.value)
    }

    /// 무인 실행이 메시지에서 읽은 계정·비밀번호를 메모리에 옮겨 적지 못하게 브리핑의 기록에서만 막는다.
    static func looksSecret(_ text: String) -> Bool {
        text.contains(secretWords)
    }

    nonisolated(unsafe) private static let secretWords =
        /비밀번호|패스워드|암호|토큰|인증\s*코드|password|passwd|token|secret|api[\s_-]?key/.ignoresCase()
}

extension Source {
    /// 메모리가 확인한 곳으로 받는 이름. 앱의 이름(`chat`)과 기존 메모리의 이름(`메신저`)을 모두 읽는다.
    init?(memoryName: String) {
        switch memoryName {
        case "Slack", "slack": self = .slack
        case "메신저", "chat": self = .chat
        case "메일", "mail": self = .mail
        case "업무", "task": self = .task
        default: return nil
        }
    }

    /// 화면과 확인 요청에 쓰는 이름. 기존 메모리와 같다.
    public var memoryName: String {
        switch self {
        case .slack: "Slack"
        case .chat: "메신저"
        case .mail: "메일"
        case .task: "업무"
        }
    }
}

// MARK: - 보여 주기

extension Memory {
    /// 확인 요청 한 줄. 브리핑의 확인 범위에 쓴다. 예: `사람 천예시 — 소속, 직책·역할 모름`.
    public func askText(_ ask: MemoryAsk) -> String {
        var parts: [String] = []
        if !ask.missing.isEmpty {
            parts.append(ask.missing.map { $0.label(in: ask.kind) }.joined(separator: ", ") + " 모름")
        }
        for field in ask.kind.askFields {
            guard let value = ask.seen[field] else { continue }
            let now = self[ask.kind][ask.name]?[field]
            parts.append("\(field.label(in: ask.kind)) \"\(value)\"(으)로 보임, 지금 값 " + (now.map { "\"\($0)\"" } ?? "없음"))
        }
        return "\(ask.kind.label) \(ask.name) — \(parts.joined(separator: " · "))"
    }

    /// 브리핑이 기록한 항목 수. "브리핑이 기록한 것만 지우기"가 지우는 항목이다.
    public var briefingEntryCount: Int {
        MemoryKind.allCases.reduce(0) { total, kind in
            total + self[kind].values.count { if case .briefing = $0.author { true } else { false } }
        }
    }
}

// MARK: - 파일 검사

extension Memory {
    /// 파일에서 읽은 내용이 규칙에 맞는지 확인하고, 공백을 맞춘 값을 돌려준다. 손으로 고치다 깨진
    /// 파일을 조용히 덮어쓰지 않기 위해서다.
    public func validated() throws(MemoryError) -> Memory {
        func broken(_ part: String) -> MemoryError { MemoryError("메모리 파일의 `\(part)`이(가) 잘못됐습니다.") }

        var checked = Memory()
        for (field, value) in me {
            let text = try MemoryText.clean(value, limit: MemoryLimit.text, what: field.label)
            if !text.isEmpty { checked.me[field] = text }
        }
        guard rules.count <= MemoryLimit.rules else { throw broken("rules") }
        checked.rules = try rules.map { rule throws(MemoryError) in
            MemoryRule(text: try MemoryText.clean(rule.text, limit: MemoryLimit.text, what: "판단 규칙"), at: rule.at)
        }
        for kind in MemoryKind.allCases {
            for (name, entry) in self[kind] {
                let cleanName = try MemoryText.clean(name, limit: MemoryLimit.name, what: "이름")
                guard !cleanName.isEmpty else { throw broken(kind.section) }
                let fields = try Self.cleanFields(kind, entry.fields)
                checked[kind][cleanName] = MemoryEntry(fields: fields, author: entry.author, at: entry.at)
            }
        }
        guard asks.count <= MemoryLimit.asks, muted.count <= MemoryLimit.muted else { throw MemoryError("메모리 파일의 확인 요청이 잘못됐습니다.") }
        checked.asks = try asks.map { ask throws(MemoryError) in
            let name = try MemoryText.clean(ask.name, limit: MemoryLimit.name, what: "이름")
            guard ask.missing.allSatisfy(ask.kind.askFields.contains),
                  ask.seen.keys.allSatisfy(ask.kind.autoFields.contains),
                  !name.isEmpty, !(ask.missing.isEmpty && ask.seen.isEmpty)
            else { throw MemoryError("확인 요청의 모양이 다릅니다.") }
            var seen: [MemoryField: String] = [:]
            for (field, value) in ask.seen {
                seen[field] = try MemoryText.clean(value, limit: MemoryLimit.text, what: field.label(in: ask.kind))
            }
            guard ask.guess.keys.allSatisfy(ask.missing.contains), ask.guess.isEmpty == (ask.guessSource == nil) else {
                throw MemoryError("확인 요청의 모양이 다릅니다.")
            }
            var guess: [MemoryField: String] = [:]
            for (field, value) in ask.guess {
                guess[field] = try MemoryText.clean(value, limit: MemoryLimit.text, what: field.label(in: ask.kind))
            }
            return MemoryAsk(
                kind: ask.kind, name: name, missing: ask.kind.askFields.filter(ask.missing.contains), seen: seen,
                guess: guess, guessSource: ask.guessSource, at: ask.at
            )
        }
        checked.muted = try muted.map { topic throws(MemoryError) in
            MemoryTopic(kind: topic.kind, name: try MemoryText.clean(topic.name, limit: MemoryLimit.name, what: "이름"))
        }
        return checked
    }

    /// 칸 이름과 값을 확인한다. 빈 값은 뺀다. `memory.py`의 `clean_fields`.
    static func cleanFields(_ kind: MemoryKind, _ given: [MemoryField: String]) throws(MemoryError) -> [MemoryField: String] {
        guard given.keys.allSatisfy(kind.fields.contains) else {
            throw MemoryError("\(kind.label)에는 \(kind.fields.map(\.rawValue).joined(separator: ", "))만 적을 수 있습니다.")
        }
        var fields: [MemoryField: String] = [:]
        for (field, value) in given {
            let text = try MemoryText.clean(value, limit: MemoryLimit.text, what: field.label)
            if !text.isEmpty { fields[field] = text }
        }
        if let status = fields[.status], !ProjectStatus.all.contains(status) {
            throw MemoryError("상태는 \(ProjectStatus.all.joined(separator: ", ")) 중 하나입니다.")
        }
        return fields
    }
}

extension MemoryKind {
    /// 파일과 기존 메모리의 구획 이름.
    public var section: String {
        switch self {
        case .person: "people"
        case .project: "projects"
        case .term: "terms"
        }
    }
}

// MARK: - JSON

extension MemoryEntry: Codable {
    /// `{"fields": {"team": "QA팀"}, "by": "briefing", "source": "mail", "at": "2026-12-02"}`.
    private enum CodingKeys: String, CodingKey {
        case fields, by, source, at
    }

    private enum By: String, Codable {
        case user, briefing
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        fields = try container.decode([MemoryField: String].self, forKey: .fields)
        switch try container.decode(By.self, forKey: .by) {
        case .user: author = .user
        case .briefing: author = .briefing(source: try container.decodeIfPresent(Source.self, forKey: .source))
        }
        at = try container.decode(LocalDay.self, forKey: .at)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(fields, forKey: .fields)
        switch author {
        case .user:
            try container.encode(By.user, forKey: .by)
        case .briefing(let source):
            try container.encode(By.briefing, forKey: .by)
            try container.encodeIfPresent(source, forKey: .source)
        }
        try container.encode(at, forKey: .at)
    }
}

extension MemoryAsk: Codable {
    /// `{"kind": "person", "name": "천예시", "missing": ["team"], "seen": {}, "guess": {"team": "모바일팀"},
    /// "guessSource": "chat", "at": ...}`. 추정이 없으면 `guess`와 `guessSource`를 적지 않는다. 추정이
    /// 생기기 전에 저장한 파일도 그대로 읽는다.
    private enum CodingKeys: String, CodingKey {
        case kind, name, missing, seen, guess, guessSource, at
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        kind = try container.decode(MemoryKind.self, forKey: .kind)
        name = try container.decode(String.self, forKey: .name)
        missing = try container.decode([MemoryField].self, forKey: .missing)
        seen = try container.decode([MemoryField: String].self, forKey: .seen)
        guess = try container.decodeIfPresent([MemoryField: String].self, forKey: .guess) ?? [:]
        guessSource = try container.decodeIfPresent(Source.self, forKey: .guessSource)
        at = try container.decode(Date.self, forKey: .at)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(kind, forKey: .kind)
        try container.encode(name, forKey: .name)
        try container.encode(missing, forKey: .missing)
        try container.encode(seen, forKey: .seen)
        if !guess.isEmpty {
            try container.encode(guess, forKey: .guess)
            try container.encodeIfPresent(guessSource, forKey: .guessSource)
        }
        try container.encode(at, forKey: .at)
    }
}

extension Memory: Codable {
    private enum CodingKeys: String, CodingKey {
        case version, me, rules, people, projects, terms, asks, muted
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let version = try container.decode(Int.self, forKey: .version)
        guard version == Self.formatVersion else {
            throw DecodingError.dataCorruptedError(forKey: .version, in: container, debugDescription: "Unknown memory version \(version)")
        }
        me = try container.decode([MeField: String].self, forKey: .me)
        rules = try container.decode([MemoryRule].self, forKey: .rules)
        people = try container.decode([String: MemoryEntry].self, forKey: .people)
        projects = try container.decode([String: MemoryEntry].self, forKey: .projects)
        terms = try container.decode([String: MemoryEntry].self, forKey: .terms)
        asks = try container.decode([MemoryAsk].self, forKey: .asks)
        muted = try container.decode([MemoryTopic].self, forKey: .muted)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.formatVersion, forKey: .version)
        try container.encode(me, forKey: .me)
        try container.encode(rules, forKey: .rules)
        try container.encode(people, forKey: .people)
        try container.encode(projects, forKey: .projects)
        try container.encode(terms, forKey: .terms)
        try container.encode(asks, forKey: .asks)
        try container.encode(muted, forKey: .muted)
    }
}
