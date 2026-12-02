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
    }

    struct SlackStatus: Decodable, Hashable {
        enum Status: String, Decodable {
            case read, unavailable, notRequested
        }

        let status: Status
        let messages: Int
        let reason: String?
    }

    struct CoverageItem: Decodable, Hashable {
        let slack: SlackStatus
        /// AI가 일부만 읽은 범위.
        let notes: [String]
    }

    let todos: [TodoItem]
    let handled: [HandledItem]
    let digests: [DigestItem]
    let coverage: CoverageItem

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

/// 답으로 만든 브리핑과 받아들이지 않은 참조.
struct CheckedAnswer: Hashable {
    let briefing: Briefing
    /// 형식이 틀렸거나 입력에 없던 항목을 가리킨 참조. 나온 순서대로. Slack 참조는 AI가 직접
    /// 읽으므로 형식만 맞으면 받아들인다.
    let droppedRefs: [String]
    /// 형식이 틀렸거나 `due` 없이 온 `dueAt` 값. 나온 순서대로. 그 할 일은 기한 시각 없이 남는다.
    let droppedDueAts: [String]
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
        let digests = self.digests.map { Digest(source: $0.source, place: $0.place, text: $0.text) }

        let briefing = Briefing(
            kind: input.kind, createdAt: createdAt, runner: runner,
            todos: todos, handled: handled, digests: digests,
            coverage: checkedCoverage(for: input)
        )
        return CheckedAnswer(briefing: briefing, droppedRefs: dropped, droppedDueAts: droppedDueAts)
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
        return Coverage(checked: checked, unavailable: unavailable, partial: partial)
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
