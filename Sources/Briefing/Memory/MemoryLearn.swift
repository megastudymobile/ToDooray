// Author: JunyoungJung · 2026-12-02
import Foundation

/// 전체 브리핑이 메모리에 보태자고 낸 것: 새로 확인한 사실과 확인 요청. `memory.py learn`의 입력과
/// 같은 내용이다. AI의 답(`Answer`)과 디버그 콘솔의 JSON(`init(patchJSON:)`)이 이 값이 된다.
public struct MemoryProposal: Hashable, Sendable {
    /// 사실 하나. 어느 칸을 적을 수 있는지는 `Memory.learning`이 확인한다.
    public struct Fact: Hashable, Sendable {
        public var kind: MemoryKind
        public var name: String
        public var fields: [MemoryField: String]
        /// 확인한 곳. `Slack`·`메신저`·`메일`·`업무`나 앱의 이름(`slack`·`chat`·`mail`·`task`). 없거나
        /// 모르는 이름이면 기록하지 않는다.
        public var source: String?

        public init(kind: MemoryKind, name: String, fields: [MemoryField: String], source: String?) {
            self.kind = kind
            self.name = name
            self.fields = fields
            self.source = source
        }
    }

    /// 사용자에게 물을 것 하나.
    public struct Ask: Hashable, Sendable {
        public var kind: MemoryKind
        public var name: String
        public var missing: [MemoryField]
        /// 근거 일부로 추정한 값. 묻는 칸(`missing`)에만 쓴다. 확인 요청 칸에 미리 채울 뿐 기록하지 않는다.
        public var guess: [MemoryField: String]
        /// 추정의 근거를 본 곳. `Fact.source`와 같은 이름을 받는다. 없거나 모르는 이름이면 추정을 버린다.
        public var source: String?

        public init(kind: MemoryKind, name: String, missing: [MemoryField], guess: [MemoryField: String] = [:], source: String? = nil) {
            self.kind = kind
            self.name = name
            self.missing = missing
            self.guess = guess
            self.source = source
        }
    }

    public var facts: [Fact]
    /// 급한 순서. 앞에서부터 `MemoryLimit.asksPerLearn`개만 받는다.
    public var asks: [Ask]

    public init(facts: [Fact] = [], asks: [Ask] = []) {
        self.facts = facts
        self.asks = asks
    }

    /// 보탤 것이 없다. 이때는 `learning`을 부르지 않는다.
    public var isEmpty: Bool { facts.isEmpty && asks.isEmpty }
}

/// `learning`이 한 일. 전체 브리핑의 확인 범위에 쓴다.
public struct LearnResult: Hashable, Sendable {
    /// 종류별로 새로 적거나 보탠 항목 수.
    public var learned: [MemoryKind: Int] = [:]
    /// 직접 입력이라 바꾸지 않은 항목 수. 값이 달랐으면 확인 요청으로 돌렸다.
    public var keptUser = 0
    /// 그 종류가 가득 차 적지 못한 항목 수.
    public var full = 0
    /// 이번에 새로 묻거나 물을 것이 늘어난 확인 요청의 문장(`Memory.askText`).
    public var asked: [String] = []
    /// 지금 쌓여 있는 확인 요청 수.
    public var waiting = 0

    public init(learned: [MemoryKind: Int] = [:], keptUser: Int = 0, full: Int = 0, asked: [String] = [], waiting: Int = 0) {
        self.learned = learned
        self.keptUser = keptUser
        self.full = full
        self.asked = asked
        self.waiting = waiting
    }

    public var learnedCount: Int { learned.values.reduce(0, +) }
}

extension Memory {
    /// 브리핑이 새로 알게 된 사실을 보태고, 확인하지 못한 것을 확인 요청으로 쌓은 메모리. 자기 자신은
    /// 바꾸지 않는다. `memory.py`의 `learn`과 규칙이 같다.
    ///
    /// - 판단 규칙과 내 정보는 넣을 수 없다(제안에 그런 자리가 없다).
    /// - 사람은 소속·직책, 프로젝트는 상태, 용어는 뜻만 적고, 확인한 곳(`source`)이 있어야 한다.
    /// - 직접 입력한 항목은 바꾸지 않는다. 값이 다르면 확인 요청으로 돌린다.
    /// - 비밀로 보이는 글, 200자를 넘는 글, 한 번에 10개를 넘는 사실은 받지 않는다.
    /// - 확인 요청은 앞에서부터 3개만 받고, 모두 20개까지 쌓는다. 묻지 않기로 한 항목은 묻지 않는다.
    /// - 나(`myName`이나 내 정보의 이름)는 기록하지도 묻지도 않는다.
    /// - 확인 요청의 추정 값은 묻는 칸에 미리 채울 값일 뿐이라, 맞지 않는 추정은 그 추정만 버린다.
    ///
    /// 추정 말고는 하나라도 규칙에 맞지 않으면 아무것도 보태지 않고 그 이유를 던진다.
    public func learning(_ proposal: MemoryProposal, myName: String? = nil, now: Date, timeZone: TimeZone) throws(MemoryError) -> (Memory, LearnResult) {
        guard proposal.facts.count <= MemoryLimit.learn else {
            throw MemoryError("한 번에 \(MemoryLimit.learn)개까지만 기록할 수 있습니다.")
        }
        let today = LocalDay(containing: now, in: timeZone)
        var memory = self
        var result = LearnResult()
        var asked: [MemoryTopic] = []

        for fact in proposal.facts {
            let kind = fact.kind
            let name = try MemoryText.clean(fact.name, limit: MemoryLimit.name, what: "이름")
            let (fields, source) = try Self.cleanLearned(fact)
            guard !name.isEmpty, !fields.isEmpty else { throw MemoryError("이름이나 내용이 비어 있습니다.") }
            if MemoryText.looksSecret(([name] + fields.values).joined(separator: " ")) {
                throw MemoryError("계정·비밀번호로 보이는 내용은 기록하지 않습니다.")
            }
            let topic = MemoryTopic(kind: kind, name: name)
            let known = memory[kind][name]
            if memory.isMe(topic, myName: myName) { continue }
            if let known, known.author == .user {
                result.keptUser += 1
                if memory.queueAsk(topic, seen: fields, now: now) { asked.append(topic) }
            } else if known == nil, memory[kind].count >= kind.capacity {
                result.full += 1
            } else {
                let merged = (known?.fields ?? [:]).merging(fields) { _, new in new }
                memory[kind][name] = MemoryEntry(fields: merged, author: .briefing(source: source), at: today)
                memory.settleAsk(topic)
                result.learned[kind, default: 0] += 1
            }
        }

        // 앞에서부터 정해진 수만 받는다. 넘친 물음 때문에 위의 사실 기록까지 버리지 않는다.
        for request in proposal.asks.prefix(MemoryLimit.asksPerLearn) {
            let kind = request.kind
            let name = try MemoryText.clean(request.name, limit: MemoryLimit.name, what: "이름")
            guard request.missing.allSatisfy(kind.askFields.contains) else {
                throw MemoryError("\(kind.label)에 물을 수 있는 칸은 \(kind.askFields.map(\.rawValue).joined(separator: ", "))입니다.")
            }
            guard !name.isEmpty, !request.missing.isEmpty else { throw MemoryError("확인 요청의 모양이 다릅니다.") }
            if MemoryText.looksSecret(name) {
                throw MemoryError("계정·비밀번호로 보이는 내용은 기록하지 않습니다.")
            }
            let topic = MemoryTopic(kind: kind, name: name)
            if memory.isMe(topic, myName: myName) { continue }
            let missing = kind.askFields.filter(request.missing.contains)
            let (guess, guessSource) = Self.cleanGuess(request)
            if memory.queueAsk(topic, missing: missing, guess: guess, guessSource: guessSource, now: now), !asked.contains(topic) {
                asked.append(topic)
            }
        }

        result.asked = asked.compactMap { topic in memory.ask(for: topic).map(memory.askText) }
        result.waiting = memory.asks.count
        return (memory, result)
    }

    /// 브리핑이 기록할 수 있는 칸과 확인한 곳만 받는다. 근거를 메모 칸에 적지 않게 `source`를 따로 둔다.
    private static func cleanLearned(_ fact: MemoryProposal.Fact) throws(MemoryError) -> ([MemoryField: String], Source) {
        let kind = fact.kind
        guard fact.fields.keys.allSatisfy(kind.autoFields.contains) else {
            throw MemoryError("브리핑은 \(kind.label)에 \(kind.autoFields.map(\.rawValue).joined(separator: ", "))와 source만 기록할 수 있습니다.")
        }
        guard let name = fact.source, let source = Source(memoryName: name) else {
            throw MemoryError("`source`에 확인한 곳을 Slack, 메신저, 메일, 업무 중 하나로 적어 주세요.")
        }
        return (try cleanFields(kind, fact.fields), source)
    }

    /// 미리 채울 수 있는 추정만 남긴다: 묻는 칸의 값, 한 줄 글, 비밀로 보이지 않는 글, 상태는 정한 값 중
    /// 하나. 출처를 모르면 어디서 본 값인지 보일 수 없어 모두 버린다.
    private static func cleanGuess(_ request: MemoryProposal.Ask) -> ([MemoryField: String], Source?) {
        guard let name = request.source, let source = Source(memoryName: name) else { return ([:], nil) }
        var guess: [MemoryField: String] = [:]
        for (field, value) in request.guess where request.missing.contains(field) {
            guard let text = try? MemoryText.clean(value, limit: MemoryLimit.text, what: field.label),
                  !text.isEmpty, !MemoryText.looksSecret(text),
                  field != .status || ProjectStatus.all.contains(text)
            else { continue }
            guess[field] = text
        }
        return guess.isEmpty ? ([:], nil) : (guess, source)
    }

    /// 브리핑이 나를 다른 사람처럼 기록하거나 묻지 않게 한다. 앱은 Dooray 계정 이름을, 기존 메모리는
    /// 내 정보의 이름을 안다.
    private func isMe(_ topic: MemoryTopic, myName: String?) -> Bool {
        guard topic.kind == .person, !topic.name.isEmpty else { return false }
        return topic.name == me[.name] || topic.name == myName
    }
}

// MARK: - JSON

extension MemoryProposal {
    /// `memory.py learn --json`과 같은 JSON을 읽는다. 디버그 콘솔과 테스트가 쓴다.
    ///
    ///     {"people": {"김예시": {"team": "QA팀", "source": "메일"}},
    ///      "projects": {"예시-프로젝트": {"status": "진행", "source": "업무"}},
    ///      "terms": {"DO": {"note": "Device Owner", "source": "메신저"}},
    ///      "asks": [{"kind": "person", "name": "천예시", "missing": ["team", "role"],
    ///                "guess": {"team": "모바일팀"}, "source": "메신저"}]}
    ///
    /// 모양만 여기서 확인하고(넣을 수 있는 구획, 아는 칸 이름, 글자 값), 나머지 규칙은 `learning`이
    /// 확인한다. 이름 순서는 JSON 객체의 순서를 따르지 않는다.
    public init(patchJSON data: Data) throws(MemoryError) {
        let sections = MemoryKind.allCases.map(\.section)
        guard let object = try? JSONSerialization.jsonObject(with: data) else {
            throw MemoryError("learn의 JSON이 JSON이 아닙니다.")
        }
        guard let patch = object as? [String: Any], !patch.isEmpty, Set(patch.keys).isSubset(of: sections + ["asks"]) else {
            throw MemoryError("learn에는 \(sections.joined(separator: ", ")), asks만 넣을 수 있습니다.")
        }
        let factCount = sections.reduce(0) { total, section in total + ((patch[section] as? [String: Any])?.count ?? 0) }
        guard factCount <= MemoryLimit.learn else { throw MemoryError("한 번에 \(MemoryLimit.learn)개까지만 기록할 수 있습니다.") }

        var facts: [Fact] = []
        for kind in MemoryKind.allCases {
            guard let raw = patch[kind.section] else { continue }
            guard let entries = raw as? [String: Any] else { throw MemoryError("`\(kind.section)`은 이름별 객체여야 합니다.") }
            for name in entries.keys.sorted() {
                let refused = MemoryError("브리핑은 \(kind.label)에 \(kind.autoFields.map(\.rawValue).joined(separator: ", "))와 source만 기록할 수 있습니다.")
                guard let given = entries[name] as? [String: Any] else { throw refused }
                var fields: [MemoryField: String] = [:]
                var source: String?
                for (key, value) in given {
                    if key == "source" {
                        source = value as? String ?? ""
                        continue
                    }
                    guard let field = MemoryField(patchName: key) else { throw refused }
                    guard let text = value as? String else { throw MemoryError("\(field.label)은(는) 글자여야 합니다.") }
                    fields[field] = text
                }
                facts.append(Fact(kind: kind, name: name, fields: fields, source: source))
            }
        }

        var rawAsks: [Any] = []
        if let value = patch["asks"] {
            guard let list = value as? [Any] else { throw MemoryError("`asks`는 목록이어야 합니다.") }
            rawAsks = list
        }
        var asks: [Ask] = []
        // `learning`과 같이 앞에서부터 정해진 수만 본다. 넘친 물음은 모양이 틀려도 버린다.
        for raw in rawAsks.prefix(MemoryLimit.asksPerLearn) {
            let shape = MemoryError("확인 요청의 모양이 다릅니다.")
            guard let ask = raw as? [String: Any], Set(ask.keys).isSubset(of: ["kind", "name", "missing", "guess", "source"]),
                  let kind = (ask["kind"] as? String).flatMap(MemoryKind.init(rawValue:))
            else { throw shape }
            guard let name = ask["name"] as? String else { throw MemoryError("이름은(는) 글자여야 합니다.") }
            let missingNames: [Any]
            if let value = ask["missing"] {
                guard let list = value as? [Any] else { throw shape }
                missingNames = list
            } else {
                missingNames = []
            }
            let missing = try missingNames.map { value throws(MemoryError) -> MemoryField in
                guard let text = value as? String, let field = MemoryField(patchName: text), kind.askFields.contains(field) else {
                    throw MemoryError("\(kind.label)에 물을 수 있는 칸은 \(kind.askFields.map(\.rawValue).joined(separator: ", "))입니다.")
                }
                return field
            }
            var guess: [MemoryField: String] = [:]
            if let value = ask["guess"] {
                guard let given = value as? [String: Any] else { throw shape }
                for (key, text) in given {
                    guard let field = MemoryField(patchName: key), let text = text as? String else { throw shape }
                    guess[field] = text
                }
            }
            let source: String?
            if let value = ask["source"] {
                guard let text = value as? String else { throw shape }
                source = text
            } else {
                source = nil
            }
            asks.append(Ask(kind: kind, name: name, missing: missing, guess: guess, source: source))
        }
        self.init(facts: facts, asks: asks)
    }
}

extension MemoryField {
    /// 기존 메모리의 칸 이름(`my_role`)도 읽는다.
    init?(patchName: String) {
        if patchName == "my_role" {
            self = .myRole
        } else {
            self.init(rawValue: patchName)
        }
    }
}
