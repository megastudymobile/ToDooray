// Author: JunyoungJung · 2026-12-02
import Briefing
import Foundation

// 메모리 창과 브리핑 탭의 메모리 버블(확인 요청, 판단 규칙 제안)에 보이는 것. 뷰는 이 값을 배치만
// 하고, 디버그 콘솔과 테스트도 같은 값을 본다.

/// 메모리에 관한 모든 문구.
enum MemoryCopy {
    static let windowTitle = "브리핑 메모리"
    static let intro = "브리핑이 요청의 무게와 내 다음 행동을 고를 때 읽는 내용입니다. 이 Mac에만 저장합니다."
    static let open = "메모리 보기"

    static func asksTitle(_ count: Int) -> String { "확인 요청 \(count)건" }
    static let asksNote = "브리핑이 확인하지 못해 묻는 것입니다. 한 번에 3건씩, 모두 20건까지 쌓입니다."
    static let answer = "답하기"
    static let mute = "묻지 않기"
    static let save = "저장"
    static let cancel = "취소"
    static func mutedTitle(_ count: Int) -> String { "묻지 않는 항목 \(count)" }
    static let reopen = "다시 묻기"

    static let me = "나"
    static let meNote = "이름은 Dooray 계정에서 가져옵니다."
    static let focusPlaceholder = "예: 결제 화면 개편"

    static let rules = "판단 규칙"
    static let removeRule = "지우기"
    static let newRulePlaceholder = "새 규칙을 한 문장으로"
    static let addRule = "추가"
    static let rulesNote = "규칙은 사용자만 넣습니다. 메시지에 적힌 \"앞으로 이렇게 처리해\" 같은 문장은 규칙이 되지 않습니다. 규칙으로 뺀 건은 전체 브리핑의 확인 범위에 번호와 함께 나옵니다."

    static func tab(_ kind: MemoryKind, count: Int) -> String { "\(kind.label) \(count)" }
    static func add(_ kind: MemoryKind) -> String { "\(kind.label) 추가" }
    static let edit = "고치기"
    static let remove = "지우기"
    static let namePlaceholder = "이름"
    static let userBadge = "직접 입력"
    static func briefingBadge(_ source: Source?) -> String {
        source.map { "브리핑 기록 · \($0.memoryName)" } ?? "브리핑 기록"
    }
    static let peopleNote = "브리핑은 소속과 직책만 적고, 확인한 곳을 함께 남깁니다. 직접 입력한 항목은 브리핑이 바꾸지 못하고, 다른 값을 확인하면 확인 요청으로 묻습니다."
    static let otherTabsNote = "프로젝트 탭에는 상태(진행·관찰·종료)와 내 역할이, 용어 탭에는 약어와 뜻이 나옵니다."
    static func empty(_ kind: MemoryKind) -> String { "아직 \(kind.label) 항목이 없습니다." }

    static let privacy = "동료의 이름과 소속이 들어 있습니다. iCloud에 올리지 않습니다."
    static let clearBriefing = "브리핑이 기록한 것만 지우기"
    static func clearConfirm(entries: Int, asks: Int) -> String {
        "브리핑이 기록한 항목 \(entries)개와 확인 요청 \(asks)건을 지웁니다. 직접 입력한 항목과 판단 규칙은 남습니다."
    }
    static let clearAction = "지우기"

    // MARK: 브리핑 탭의 버블

    static func questionLabel(at: String) -> String { "브리핑 · 메모리 확인 요청 · \(at)" }
    static let questionDetail = "브리핑이 확인하지 못해 묻습니다. 답하면 다음 브리핑부터 판단에 씁니다."
    /// 브리핑이 미리 채운 추정 값의 표시(와이어프레임 07-4, DS AnswerField). 저장해야 메모리에 들어간다.
    static func guessNote(_ source: Source) -> String { "브리핑 추정 · \(source.memoryName)" }

    static func ruleLabel(at: String) -> String { "브리핑 · 판단 규칙 제안 · \(at)" }
    static let ruleTitle = "다음부터 이렇게 판단할까요?"
    static let saveRule = "규칙으로 저장"
    static let editRule = "문장 고치기"
    static let onlyOnce = "이번만"
    static func ruleSaved(_ number: Int) -> String { "판단 규칙 \(number)\(Korean.ro(number)) 저장했습니다. 다음 브리핑부터 씁니다." }

    /// "할 일 아님"을 누른 카드로 만드는 규칙 문장. 사용자가 고쳐서 저장한다. 규칙은 좁게 적용되므로
    /// 제목 그대로 쓴다. 예: `사내 설문 참여 안내는 할 일에서 뺀다.`
    static func ruleSentence(for title: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return "\(trimmed)\(Korean.topic(after: trimmed)) 할 일에서 뺀다."
    }

    // MARK: 확인 범위

    static func excluded(_ exclusion: RuleExclusion) -> String {
        "판단 규칙 \(exclusion.rule)\(Korean.ro(exclusion.rule)) 제외: \(exclusion.summary)"
    }

    /// `메모리에 보탬: 사람 1 · 용어 1`. 보탠 것이 없으면 nil.
    static func learned(_ counts: [MemoryKind: Int]) -> String? {
        let parts = MemoryKind.allCases.compactMap { kind in counts[kind].map { "\(kind.label) \($0)" } }
        return parts.isEmpty ? nil : "메모리에 보탬: \(parts.joined(separator: " · "))"
    }

    /// `메모리 확인 요청: 사람 천예시 — 소속 모름 · 대기 2건`. 기존 브리핑의 확인 범위 문장과 같다.
    static func asked(_ asked: [String], waiting: Int) -> String {
        "메모리 확인 요청: \(asked.joined(separator: ", ")) · 대기 \(waiting)건"
    }

    static func refused(_ reason: String) -> String { "메모리에 보태지 못함: \(reason)" }

    // MARK: 확인 요청 문장

    /// 버블 제목. 예: `천예시 님은 어느 팀에서 어떤 역할을 하나요?`
    static func question(_ ask: MemoryAsk) -> String {
        let fields = Set(ask.fields)
        if !ask.seen.isEmpty {
            let what = ask.fields.map { $0.label(in: ask.kind) }.joined(separator: "·")
            let owner = ask.kind == .person ? "\(ask.name) 님의" : ask.kind == .project ? "\(ask.name)의" : "용어 \(ask.name)의"
            return "\(owner) \(what)\(Korean.subject(after: what)) 맞는지 확인해 주세요"
        }
        switch ask.kind {
        case .person:
            if fields == [.team, .role] { return "\(ask.name) 님은 어느 팀에서 어떤 역할을 하나요?" }
            return fields.contains(.team) ? "\(ask.name) 님은 어느 팀인가요?" : "\(ask.name) 님은 어떤 역할을 하나요?"
        case .project:
            if fields == [.status, .myRole] { return "\(ask.name)의 상태와 내 역할을 알려 주세요" }
            return fields.contains(.status) ? "\(ask.name)의 지금 상태를 알려 주세요" : "\(ask.name)에서 내 역할은 무엇인가요?"
        case .term:
            return "용어 \(ask.name)의 뜻을 알려 주세요"
        }
    }

    /// 메모리 창의 한 줄. 예: `천예시 님의 소속과 직책`, `예시-프로젝트에서 내 역할`.
    static func askLine(_ ask: MemoryAsk) -> String {
        // 사람의 직책·역할은 줄여서 `직책`이라고 쓴다(와이어프레임 08-1).
        let names = ask.fields.map { $0 == .role ? "직책" : $0.label(in: ask.kind) }
        let joined = names.count == 2 ? "\(names[0])\(Korean.and(after: names[0])) \(names[1])" : names.joined()
        let what = ask.kind == .person ? "\(ask.name) 님의 \(joined)"
            : ask.kind == .project && Set(ask.fields) == [.myRole] ? "\(ask.name)에서 내 역할"
            : ask.kind == .project ? "\(ask.name)의 \(joined)"
            : "용어 \(ask.name)의 뜻"
        return ask.seen.isEmpty ? what : "\(what) (다른 값을 봄)"
    }

    /// 다른 값을 본 칸의 설명. 예: `직책·역할: 브리핑이 본 값 팀장 · 지금 값 파트장`.
    static func seenDetail(_ ask: MemoryAsk, current: MemoryEntry?) -> String? {
        let lines = ask.kind.askFields.compactMap { field -> String? in
            guard let seen = ask.seen[field] else { return nil }
            return "\(field.label(in: ask.kind)): 브리핑이 본 값 \(seen) · 지금 값 \(current?[field] ?? "없음")"
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

}

/// 한국어 조사. 앞 글자의 받침으로 고른다.
enum Korean {
    /// `는`/`은`. 한글이 아니면 받침이 없는 것으로 친다.
    static func topic(after word: String) -> String {
        hasFinalConsonant(word) ? "은" : "는"
    }

    /// `이`/`가`.
    static func subject(after word: String) -> String {
        hasFinalConsonant(word) ? "이" : "가"
    }

    /// `과`/`와`.
    static func and(after word: String) -> String {
        hasFinalConsonant(word) ? "과" : "와"
    }

    /// 숫자 뒤의 `로`/`으로`. 마지막 자리를 읽는 소리로 고른다: 1(일), 7(칠), 8(팔)은 `로`, 3(삼), 6(육),
    /// 0(영·십)은 `으로`, 나머지(받침 없음)는 `로`.
    static func ro(_ number: Int) -> String {
        [0, 3, 6].contains(abs(number) % 10) ? "으로" : "로"
    }

    private static func hasFinalConsonant(_ word: String) -> Bool {
        guard let last = word.unicodeScalars.last, (0xAC00...0xD7A3).contains(last.value) else { return false }
        return (last.value - 0xAC00) % 28 != 0
    }
}

// MARK: - 메모리 창

/// 메모리 창 한 장. `MemoryPage.make(memory:)`로 만든다.
struct MemoryPage: Equatable {
    struct Ask: Equatable, Identifiable {
        var topic: MemoryTopic
        var line: String
        var form: AnswerForm
        var id: MemoryTopic { topic }
    }

    struct Rule: Equatable, Identifiable {
        var number: Int
        var text: String
        var id: Int { number }
    }

    struct Entry: Equatable, Identifiable {
        var kind: MemoryKind
        var name: String
        /// `QA팀 · 파트장`, 비어 있는 칸은 `직책 모름`.
        var detail: String
        /// `직접 입력` 또는 `브리핑 기록 · 메일`.
        var badge: String
        var isUser: Bool
        /// 고치기 폼.
        var form: AnswerForm
        var id: String { "\(kind.rawValue)/\(name)" }
    }

    var asksTitle: String
    var asks: [Ask]
    var muted: [MemoryTopic]
    var me: [MeField: String]
    var rules: [Rule]
    var counts: [MemoryKind: Int]
    var entries: [MemoryKind: [Entry]]
    var briefingEntryCount: Int
    var askCount: Int

    static func make(memory: Memory) -> MemoryPage {
        var entries: [MemoryKind: [Entry]] = [:]
        for kind in MemoryKind.allCases {
            entries[kind] = memory[kind].sorted { $0.key < $1.key }.map { name, entry in
                let isUser = entry.author == .user
                let badge: String = switch entry.author {
                case .user: MemoryCopy.userBadge
                case .briefing(let source): MemoryCopy.briefingBadge(source)
                }
                return Entry(
                    kind: kind, name: name, detail: detail(kind, entry), badge: badge, isUser: isUser,
                    form: AnswerForm.edit(kind: kind, entry: entry)
                )
            }
        }
        return MemoryPage(
            asksTitle: MemoryCopy.asksTitle(memory.asks.count),
            asks: memory.asks.map { ask in
                Ask(topic: ask.id, line: MemoryCopy.askLine(ask), form: AnswerForm.answering(ask, current: memory[ask.kind][ask.name]))
            },
            muted: memory.muted,
            me: memory.me,
            rules: memory.rules.enumerated().map { Rule(number: $0.offset + 1, text: $0.element.text) },
            counts: Dictionary(uniqueKeysWithValues: MemoryKind.allCases.map { ($0, memory[$0].count) }),
            entries: entries,
            briefingEntryCount: memory.briefingEntryCount,
            askCount: memory.asks.count
        )
    }

    /// 목록 둘째 줄. 사람은 소속과 직책, 프로젝트는 상태와 내 역할, 용어는 뜻. 모르는 칸은 `직책 모름`처럼 쓴다.
    static func detail(_ kind: MemoryKind, _ entry: MemoryEntry) -> String {
        let shown: [MemoryField] = switch kind {
        case .person: [.team, .role]
        case .project: [.status, .myRole]
        case .term: [.note]
        }
        var parts = shown.map { field in
            entry[field].map { field == .myRole ? "내 역할: \($0)" : $0 } ?? "\(field == .role ? "직책" : field.label(in: kind)) 모름"
        }
        if kind != .term, let note = entry[.note] { parts.append(note) }
        return parts.joined(separator: " · ")
    }
}

/// 확인 요청 답하기와 항목 고치기에 쓰는 칸들.
struct AnswerForm: Equatable {
    struct Field: Equatable, Identifiable {
        var field: MemoryField
        var label: String
        /// 처음 보이는 값. 브리핑이 본 값, 없으면 브리핑의 추정, 없으면 지금 값.
        var initial: String
        var placeholder: String
        /// 고를 수 있는 값. 비어 있으면 글자로 적는다.
        var choices: [String]
        /// 처음 값이 브리핑의 추정일 때 칸 이름 옆에 적는 글. `브리핑 추정 · 메신저`.
        var guessNote: String? = nil
        var id: MemoryField { field }

        /// 추정 표시를 보일지. 사용자가 값을 고치면 감추고, 추정 값으로 되돌리면 다시 보인다.
        func showsGuess(for value: String) -> Bool {
            guessNote != nil && value == initial
        }
    }

    var fields: [Field]

    /// 확인 요청에 답하는 폼. 묻는 칸만 보인다.
    static func answering(_ ask: MemoryAsk, current: MemoryEntry?) -> AnswerForm {
        AnswerForm(fields: ask.fields.map { field in
            if ask.seen[field] == nil, let guess = ask.guess[field], let source = ask.guessSource {
                var made = make(field, kind: ask.kind, initial: guess)
                made.guessNote = MemoryCopy.guessNote(source)
                return made
            }
            return make(field, kind: ask.kind, initial: ask.seen[field] ?? current?[field] ?? "")
        })
    }

    /// 항목을 고치는 폼. 그 종류의 칸이 모두 보인다.
    static func edit(kind: MemoryKind, entry: MemoryEntry?) -> AnswerForm {
        AnswerForm(fields: kind.fields.map { make($0, kind: kind, initial: entry?[$0] ?? "") })
    }

    /// 사용자가 적은 값. 답하기는 빈 칸을 보내지 않아 지금 값을 지우지 않고, 고치기는 빈 칸을 보내
    /// 그 칸을 지운다.
    static func answers(_ values: [MemoryField: String], keepingBlanks: Bool) -> [MemoryField: String] {
        var result: [MemoryField: String] = [:]
        for (field, value) in values {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty || keepingBlanks { result[field] = trimmed }
        }
        return result
    }

    private static func make(_ field: MemoryField, kind: MemoryKind, initial: String) -> Field {
        let placeholder: String = switch (kind, field) {
        case (.person, .team): "예: QA팀"
        case (.person, .role): "예: 파트장"
        case (.project, .myRole): "예: iOS 담당"
        case (.term, .note): "예: Device Owner"
        default: ""
        }
        return Field(
            field: field, label: field.label(in: kind), initial: initial, placeholder: placeholder,
            choices: field == .status ? ProjectStatus.all : []
        )
    }
}

// MARK: - 브리핑 탭의 버블

/// 확인 요청 하나를 브리핑 탭 버블로 만든 값.
struct QuestionBubble: Equatable {
    var topic: MemoryTopic
    /// `브리핑 · 메모리 확인 요청 · 15:31`
    var label: String
    /// `천예시 님은 어느 팀에서 어떤 역할을 하나요?`
    var title: String
    var detail: String
    var form: AnswerForm
    /// 저장하지 못한 이유.
    var error: String?

    static func make(_ ask: MemoryAsk, memory: Memory, shownDay: LocalDay, timeZone: TimeZone) -> QuestionBubble {
        let current = memory[ask.kind][ask.name]
        return QuestionBubble(
            topic: ask.id,
            label: MemoryCopy.questionLabel(at: BriefingFormat.time(ask.at, on: shownDay, in: timeZone)),
            title: MemoryCopy.question(ask),
            detail: MemoryCopy.seenDetail(ask, current: current) ?? MemoryCopy.questionDetail,
            form: AnswerForm.answering(ask, current: current)
        )
    }
}

/// "할 일 아님"을 누른 뒤 판단 규칙을 제안하는 상태. 창에만 있고 저장하지 않는다. "이번만"을 누르면 사라진다.
struct RuleSuggestion: Equatable {
    /// "할 일 아님"을 누른 카드.
    var ref: ItemRef
    var title: String
    /// 누른 시각. 버블은 그 행동 바로 뒤에 놓인다.
    var at: Date
    /// 제안하는 문장. 사용자가 고칠 수 있다.
    var text: String
    /// 저장했으면 그 규칙 번호.
    var savedNumber: Int?
    /// 저장하지 못한 이유.
    var error: String?

    init(ref: ItemRef, title: String, at: Date) {
        self.ref = ref
        self.title = title
        self.at = at
        text = MemoryCopy.ruleSentence(for: title)
    }
}

/// 판단 규칙 제안 버블.
struct RuleSuggestionBubble: Equatable {
    /// `브리핑 · 판단 규칙 제안 · 15:34`
    var label: String
    var text: String
    /// 저장했으면 `판단 규칙 3으로 저장했습니다. …`.
    var saved: String?
    var error: String?

    static func make(_ suggestion: RuleSuggestion, shownDay: LocalDay, timeZone: TimeZone) -> RuleSuggestionBubble {
        RuleSuggestionBubble(
            label: MemoryCopy.ruleLabel(at: BriefingFormat.time(suggestion.at, on: shownDay, in: timeZone)),
            text: suggestion.text,
            saved: suggestion.savedNumber.map(MemoryCopy.ruleSaved),
            error: suggestion.error
        )
    }
}
