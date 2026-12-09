// Author: JunyoungJung · 2026-12-02
import DooraySync
import Foundation

/// `Prompts/schema/briefing.json`이 정한 실행기의 답. 이 경계에서 한 번만 디코딩하고
/// `briefing(for:runner:createdAt:)`로 `Briefing`이 된다. 앱의 다른 곳은 AI의 JSON을 읽지 않는다.
struct Answer: Decodable, Hashable {
    struct TodoItem: Decodable, Hashable {
        let refs: [String]
        let title: String
        let nextAction: String
        let due: String?
        /// `YYYY-MM-DD`나 `YYYY-MM-DDTHH:MM`(입력의 시간대). 경계에서 `Todo.dueAt`으로 바꾼다.
        let dueAt: String?
        let place: String
    }

    struct HandledItem: Decodable, Hashable {
        let refs: [String]
        let summary: String
        let evidence: String
        let place: String
    }

    struct DigestItem: Decodable, Hashable {
        let source: Source
        let place: String
        let text: String
        /// 요약의 근거인 항목. 스키마는 요구하지만, 이 값이 생기기 전 형식의 답도 받으려고 비어 있어도 된다.
        let refs: [String]?
    }

    struct SlackStatus: Decodable, Hashable {
        enum Status: String, Decodable {
            case read, unavailable, notRequested
        }

        let status: Status
        let messages: Int
        let reason: String?
    }

    struct ExcludedItem: Decodable, Hashable {
        let rule: Int
        let summary: String
    }

    struct CoverageItem: Decodable, Hashable {
        let slack: SlackStatus
        /// AI가 일부만 읽은 범위.
        let notes: [String]
        /// 판단 규칙으로 뺀 건. 메모리 전의 답에는 없다.
        let excluded: [ExcludedItem]?
    }

    let todos: [TodoItem]
    let handled: [HandledItem]
    let digests: [DigestItem]
    let coverage: CoverageItem
    /// 전체 브리핑이 메모리에 보태자고 낸 것. 없거나 null이면 nil이다.
    let memory: MemoryAnswer?

    /// 답을 디코딩한다. 오류에는 JSON이 깨진 위치만 담고 값은 담지 않으므로 화면과 로그에 써도 된다.
    static func decode(_ data: Data) -> Result<Answer, RunFailure> {
        do {
            return .success(try JSONDecoder().decode(Answer.self, from: data))
        } catch let error as DecodingError {
            return .failure(.invalidAnswer(describe(error)))
        } catch {
            return .failure(.invalidAnswer("not JSON"))
        }
    }

    private static func describe(_ error: DecodingError) -> String {
        func path(_ keys: [any CodingKey]) -> String {
            let text = keys.map { $0.intValue.map { "[\($0)]" } ?? ".\($0.stringValue)" }.joined()
            return text.isEmpty ? "answer" : "answer" + text
        }
        switch error {
        case .keyNotFound(let key, let context): return "\(path(context.codingPath + [key])) is missing"
        case .typeMismatch(_, let context): return "\(path(context.codingPath)) has the wrong type"
        case .valueNotFound(_, let context): return "\(path(context.codingPath)) is null"
        case .dataCorrupted(let context): return context.codingPath.isEmpty ? "not JSON" : "\(path(context.codingPath)) has an unknown value"
        @unknown default: return "unreadable"
        }
    }
}

/// 답의 `memory`. 모양이 틀려도 브리핑 전체를 버리지 않도록 따로 읽는다.
enum MemoryAnswer: Decodable, Hashable {
    case proposal(MemoryProposal)
    /// 스키마에 맞지 않았다. 아무것도 보태지 않는다.
    case unreadable

    /// 스키마의 `memory`: 사람·프로젝트·용어는 이름이 든 배열이고, 값이 없는 칸은 null이다.
    private struct Wire: Decodable {
        struct Person: Decodable {
            let name: String
            let team: String?
            let role: String?
            let source: String
        }

        struct Project: Decodable {
            let name: String
            let status: String
            let source: String
        }

        struct Term: Decodable {
            let name: String
            let note: String
            let source: String
        }

        struct Ask: Decodable {
            /// 추정 하나. 스키마는 칸 이름을 정해 두지만 모르는 칸이 와도 답 전체를 버리지 않고 그 추정만 버린다.
            struct Guess: Decodable {
                let field: String
                let value: String
            }

            let kind: MemoryKind
            let name: String
            let missing: [String]
            /// 추정이 생기기 전의 답에는 없다.
            let guess: [Guess]?
            let source: String?
        }

        let people: [Person]
        let projects: [Project]
        let terms: [Term]
        let asks: [Ask]
    }

    private struct UnknownField: Error {}

    init(from decoder: any Decoder) throws {
        do {
            let wire = try Wire(from: decoder)
            var facts: [MemoryProposal.Fact] = []
            for person in wire.people {
                var fields: [MemoryField: String] = [:]
                fields[.team] = person.team
                fields[.role] = person.role
                facts.append(.init(kind: .person, name: person.name, fields: fields, source: person.source))
            }
            facts += wire.projects.map { .init(kind: .project, name: $0.name, fields: [.status: $0.status], source: $0.source) }
            facts += wire.terms.map { .init(kind: .term, name: $0.name, fields: [.note: $0.note], source: $0.source) }
            let asks = try wire.asks.map { ask in
                var guess: [MemoryField: String] = [:]
                for item in ask.guess ?? [] {
                    guard let field = MemoryField(patchName: item.field) else { continue }
                    guess[field] = item.value
                }
                return MemoryProposal.Ask(
                    kind: ask.kind, name: ask.name,
                    missing: try ask.missing.map { name in
                        guard let field = MemoryField(patchName: name) else { throw UnknownField() }
                        return field
                    },
                    guess: guess, source: ask.source
                )
            }
            self = .proposal(MemoryProposal(facts: facts, asks: asks))
        } catch {
            self = .unreadable
        }
    }

    /// 실행 결과에 담는 값.
    var suggestion: MemorySuggestion {
        switch self {
        case .proposal(let proposal): .proposal(proposal)
        case .unreadable: .unreadable
        }
    }
}

/// 답으로 만든 브리핑과 받아들이지 않은 참조.
struct CheckedAnswer: Hashable {
    let briefing: Briefing
    /// 형식이 틀렸거나 입력에 없던 항목을 가리킨 참조. 나온 순서대로. Slack 참조는 AI가 직접
    /// 읽으므로 형식만 맞으면 받아들인다.
    let droppedRefs: [String]
    /// 형식이 틀렸거나 `due` 없이 온 `dueAt` 값. 나온 순서대로. 그 할 일은 기한 시각 없이 남는다.
    let droppedDueAts: [String]
    /// 메모리에 보태자는 제안. 전체 브리핑에만 있다. 실시간 브리핑은 메모리를 읽기만 한다.
    let memory: MemorySuggestion?
}

extension Answer {
    /// 앱이 보관할 브리핑을 만든다. 참조는 형식이 맞아야 하고, Slack이 아니면 `input`에 있는 항목을
    /// 가리켜야 한다. 참조가 하나도 남지 않은 항목은 버린다. 받은 시각은 답이 아니라 입력에서
    /// 가져온다. 두레이의 확인 범위는 입력으로 세고, Slack의 확인 범위만 답에서 가져온다.
    /// `dueAt`은 정해진 형식일 때만 입력의 시간대로 읽고, 아니면 버리고 센다.
    func briefing(for input: BriefingInput, runner: RunnerName, createdAt: Date) -> CheckedAnswer {
        let known = input.knownItems
        var dropped: [String] = []
        var droppedDueAts: [String] = []

        func accepted(_ texts: [String]) -> [ItemRef] {
            var refs: [ItemRef] = []
            for text in texts {
                guard let ref = ItemRef(text), ref.source == .slack || known[ref] != nil else {
                    dropped.append(text)
                    continue
                }
                if !refs.contains(ref) { refs.append(ref) }
            }
            return refs
        }

        func receivedAt(_ refs: [ItemRef]) -> Date {
            let times = refs.compactMap { ref -> Date? in
                if case .slack(_, let ts) = ref { return Double(ts).map(Date.init(timeIntervalSince1970:)) }
                return known[ref]
            }
            return times.min() ?? input.now
        }

        func checkedDueAt(_ text: String?, due: String?) -> Date? {
            guard let text else { return nil }
            guard due != nil, let date = Self.deadline(text, in: input.timeZone) else {
                droppedDueAts.append(text)
                return nil
            }
            return date
        }

        let todos = self.todos.compactMap { item -> Todo? in
            let refs = accepted(item.refs)
            guard !refs.isEmpty else { return nil }
            let trimmed = item.due?.trimmingCharacters(in: .whitespacesAndNewlines)
            let due = trimmed?.isEmpty == false ? trimmed : nil
            return Todo(
                refs: refs, title: item.title, nextAction: item.nextAction,
                due: due, dueAt: checkedDueAt(item.dueAt, due: due),
                place: item.place, receivedAt: receivedAt(refs)
            )
        }
        let handled = self.handled.compactMap { item -> Handled? in
            let refs = accepted(item.refs)
            return refs.isEmpty ? nil : Handled(refs: refs, summary: item.summary, evidence: item.evidence, place: item.place)
        }
        let digests = self.digests.map { Digest(source: $0.source, place: $0.place, text: $0.text, refs: accepted($0.refs ?? [])) }

        let briefing = Briefing(
            kind: input.kind, createdAt: createdAt, runner: runner,
            todos: todos, handled: handled, digests: digests,
            coverage: checkedCoverage(for: input)
        )
        let memory = input.kind == .full ? self.memory?.suggestion : nil
        return CheckedAnswer(briefing: briefing, droppedRefs: dropped, droppedDueAts: droppedDueAts, memory: memory)
    }

    /// 답의 `dueAt`을 기한 지남이 시작되는 시각으로 바꾼다. `YYYY-MM-DD`는 그다음 날 0시,
    /// `YYYY-MM-DDTHH:MM`은 그 시각이다. 둘 다 `timeZone`의 벽시계로 읽는다. 다른 형식이면 nil.
    static func deadline(_ text: String, in timeZone: TimeZone) -> Date? {
        let parts = text.split(separator: "T", omittingEmptySubsequences: false).map(String.init)
        switch parts.count {
        case 1:
            guard let day = LocalDay(parts[0]) else { return nil }
            return day.adding(days: 1).date(at: midnight, in: timeZone)
        case 2:
            guard let day = LocalDay(parts[0]), let time = ClockTime(parts[1]) else { return nil }
            return day.date(at: time, in: timeZone)
        default:
            return nil
        }
    }

    private static let midnight = ClockTime(hour: 0, minute: 0)!

    private func checkedCoverage(for input: BriefingInput) -> Coverage {
        var checked: [Source: Int] = [:]
        var unavailable: [Source: String] = [:]
        var partial: [String] = []

        if let messenger = input.messenger {
            checked[.chat] = messenger.messages.count
            if messenger.faults > 0 { partial.append("메신저: 방 \(messenger.faults)개 조회 실패") }
            if messenger.gaps > 0 { partial.append("메신저: 방 \(messenger.gaps)개는 앞부분을 읽지 못함") }
            if messenger.unidentified > 0 { partial.append("메신저: 방 \(messenger.unidentified)개는 내 계정을 확인하지 못해 제외") }
        }
        if let tasks = input.tasks {
            checked[.task] = tasks.tasks.count + tasks.tasks.reduce(0) { $0 + $1.comments.count }
            partial += tasks.issues.map(Self.describe)
        }
        if let mail = input.mail {
            checked[.mail] = mail.messages.count
            if !mail.complete { partial.append("메일: 새 메일이 많아 최근 \(MailClient.scanLimit)통만 확인") }
        }
        if input.slack != nil {
            let slack = coverage.slack
            switch slack.status {
            case .read:
                checked[.slack] = max(slack.messages, 0)
            case .unavailable, .notRequested:
                let reason = slack.reason?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                unavailable[.slack] = reason.isEmpty ? "확인하지 못함" : reason
            }
        }
        partial += coverage.notes
        // 판단 규칙으로 뺀 건은 전체 브리핑만 알린다. 없는 번호를 가리키면 버린다.
        let rules = 1...max(input.context.rules.count, 1)
        let excluded: [RuleExclusion] = input.kind == .realtime || input.context.rules.isEmpty ? [] : (coverage.excluded ?? []).compactMap { item in
            let summary = item.summary.trimmingCharacters(in: .whitespacesAndNewlines)
            return rules.contains(item.rule) && !summary.isEmpty ? RuleExclusion(rule: item.rule, summary: summary) : nil
        }
        return Coverage(checked: checked, unavailable: unavailable, partial: partial, excluded: excluded)
    }

    /// 업무 수집 문제를 브리핑의 확인 범위에 보일 한국어 문장으로 바꾼다.
    private static func describe(_ issue: ScanIssue) -> String {
        switch issue {
        case .projectsFailed: "업무: 프로젝트 목록 조회 실패"
        case .projectLimit: "업무: 프로젝트가 많아 일부만 확인"
        case .postsFailed(let code): "업무: \(code) 변경 목록 일부 조회 실패"
        case .postLimit(let code): "업무: \(code) 변경이 많아 일부만 확인"
        case .commentsFailed(let key): "업무: \(key) 댓글 조회 실패"
        case .commentLimit(let key): "업무: \(key) 댓글이 많아 최근 20개만 확인"
        case .postFailed(let key): "업무: \(key) 본문 조회 실패"
        }
    }
}
