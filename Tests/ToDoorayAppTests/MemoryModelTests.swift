// Author: JunyoungJung · 2026-12-02
import Briefing
import Foundation
import Testing
@testable import ToDoorayApp

private let seoulZone = TimeZone(identifier: "Asia/Seoul")!
private let today = LocalDay("2026-12-03")!

private func dayFull() throws -> DayRecord {
    let url = URL(filePath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appending(path: "fixtures/briefing/day-full.json")
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return try decoder.decode(DayRecord.self, from: Data(contentsOf: url))
}

/// 확인 요청 둘(하나는 다른 값을 본 것)과 브리핑이 기록한 사람이 있는 메모리.
private func memory() throws -> Memory {
    var memory = Memory()
    try memory.setEntry(.person, name: "김예시", [.team: "QA팀", .role: "파트장"], today: today)
    let proposal = MemoryProposal(
        facts: [
            .init(kind: .person, name: "김예시", fields: [.role: "팀장"], source: "mail"),
            .init(kind: .person, name: "박예시", fields: [.team: "예시 운영팀"], source: "메일"),
        ],
        asks: [.init(kind: .person, name: "천예시", missing: [.team, .role])]
    )
    return try memory.learning(proposal, now: at("2026-12-03T15:30:00+09:00"), timeZone: seoulZone).0
}

private func rows(_ record: DayRecord, memory: Memory = Memory(), suggestion: RuleSuggestion? = nil, now: String = "2026-12-03T16:00:00+09:00") -> [TranscriptRow] {
    TranscriptModel.make(
        record: record, carryover: nil, webBase: nil, memory: memory, suggestion: suggestion,
        now: at(now), timeZone: seoulZone
    )
}

@Suite struct MemoryModelTests {
    // MARK: 확인 요청 버블

    @Test func questionsFollowTheBriefingThatAskedThem() throws {
        let kinds = rows(try dayFull(), memory: try memory()).map(\.kind)
        #expect(kinds == ["dayHeader", "collapsedFull", "realtime", "realtime", "action", "full", "question", "question", "action", "action"])
        let questions = rows(try dayFull(), memory: try memory()).compactMap { row -> QuestionBubble? in
            if case .question(let bubble) = row { bubble } else { nil }
        }
        #expect(questions.map(\.label) == ["브리핑 · 메모리 확인 요청 · 15:30", "브리핑 · 메모리 확인 요청 · 15:30"])
        #expect(questions.map(\.title) == ["김예시 님의 직책·역할이 맞는지 확인해 주세요", "천예시 님은 어느 팀에서 어떤 역할을 하나요?"])
        #expect(questions[0].detail == "직책·역할: 브리핑이 본 값 팀장 · 지금 값 파트장")
        #expect(questions[0].form.fields.map(\.initial) == ["팀장"])
        #expect(questions[1].detail == MemoryCopy.questionDetail)
        #expect(questions[1].form.fields.map(\.label) == ["소속", "직책·역할"])
    }

    @Test func questionsShowOnlyOnTodayAndInBothFilters() throws {
        var record = try dayFull()
        let memory = try memory()
        #expect(rows(record, memory: memory, now: "2026-12-04T10:00:00+09:00").filter { $0.kind == "question" }.isEmpty)
        let openOnly = TranscriptModel.make(
            record: record, carryover: nil, options: TranscriptOptions(filter: .openOnly), webBase: nil, memory: memory,
            now: at("2026-12-03T16:00:00+09:00"), timeZone: seoulZone
        )
        #expect(openOnly.filter { $0.kind == "question" }.count == 2)
        // 어제 물은 것은 오늘 맨 앞에 둔다.
        record.briefings = []
        record.actions = []
        var old = memory
        old.asks[0].at = at("2026-12-01T10:00:00+09:00")
        let early = rows(record, memory: old, now: "2026-12-03T09:00:00+09:00")
        #expect(early.map(\.kind).prefix(2) == ["dayHeader", "question"])
        if case .question(let bubble) = early[1] { #expect(bubble.label == "브리핑 · 메모리 확인 요청 · 12/1(화) 10:00") }
    }

    // MARK: 판단 규칙 제안

    @Test func theRuleSuggestionFollowsTheNotTodoAction() throws {
        let record = try dayFull()
        let suggestion = RuleSuggestion(ref: ItemRef("chat:2002:3001")!, title: "사내 설문 참여 안내", at: at("2026-12-03T13:05:00+09:00"))
        let shown = rows(record, suggestion: suggestion)
        let index = try #require(shown.firstIndex { $0.kind == "ruleSuggestion" })
        #expect(shown[index - 1].kind == "action")
        guard case .ruleSuggestion(let bubble) = shown[index] else { Issue.record("not a suggestion"); return }
        #expect(bubble == RuleSuggestionBubble(label: "브리핑 · 판단 규칙 제안 · 13:05", text: "사내 설문 참여 안내는 할 일에서 뺀다.", saved: nil, error: nil))

        var saved = suggestion
        saved.savedNumber = 3
        guard case .ruleSuggestion(let done) = rows(record, suggestion: saved)[index] else { Issue.record("not a suggestion"); return }
        #expect(done.saved == "판단 규칙 3으로 저장했습니다. 다음 브리핑부터 씁니다.")
        // 지난 날짜에는 보이지 않는다.
        #expect(!rows(record, suggestion: suggestion, now: "2026-12-04T10:00:00+09:00").contains { $0.kind == "ruleSuggestion" })
    }

    @Test(arguments: [
        ("사내 설문 참여 안내", "사내 설문 참여 안내는 할 일에서 뺀다."),
        ("로그인 오류 재현 경로 정리", "로그인 오류 재현 경로 정리는 할 일에서 뺀다."),
        ("점심 메뉴 공지", "점심 메뉴 공지는 할 일에서 뺀다."),
        ("주간 회의 일정 안내.", "주간 회의 일정 안내는 할 일에서 뺀다."),
        ("빌드 번호 확인", "빌드 번호 확인은 할 일에서 뺀다."),
        ("QA 요청", "QA 요청은 할 일에서 뺀다."),
        ("Release note", "Release note는 할 일에서 뺀다."),
    ])
    func ruleSentenceUsesTheCardTitle(title: String, sentence: String) {
        #expect(MemoryCopy.ruleSentence(for: title) == sentence)
    }

    // MARK: 확인 범위

    @Test func coverageShowsRuleExclusionsAndWhatMemoryLearned() throws {
        var record = try dayFull()
        let last = record.briefings[3]
        let coverage = last.coverage.with(memory: MemoryNote(learned: [.person: 1, .term: 1], asked: ["사람 천예시 — 소속, 직책·역할 모름"], waiting: 2))
        let withExclusions = Coverage(
            checked: coverage.checked, unavailable: coverage.unavailable, partial: coverage.partial,
            excluded: [RuleExclusion(rule: 2, summary: "사내 설문 참여 안내"), RuleExclusion(rule: 3, summary: "동호회 회원 모집")],
            memory: coverage.memory
        )
        record.briefings[3] = Briefing(
            id: last.id, kind: last.kind, createdAt: last.createdAt, runner: last.runner, todos: last.todos,
            handled: last.handled, digests: last.digests, coverage: withExclusions
        )
        let full = try #require(rows(record).compactMap { row -> FullBubble? in if case .full(let bubble) = row { bubble } else { nil } }.last)
        #expect(Array(full.coverage.suffix(4)) == [
            "판단 규칙 2로 제외: 사내 설문 참여 안내",
            "판단 규칙 3으로 제외: 동호회 회원 모집",
            "메모리에 보탬: 사람 1 · 용어 1",
            "메모리 확인 요청: 사람 천예시 — 소속, 직책·역할 모름 · 대기 2건",
        ])
        #expect(MemoryCopy.refused("이름이나 내용이 비어 있습니다.") == "메모리에 보태지 못함: 이름이나 내용이 비어 있습니다.")
    }

    @Test(arguments: [(1, "로"), (2, "로"), (3, "으로"), (6, "으로"), (7, "로"), (8, "로"), (10, "으로"), (11, "로"), (20, "으로")])
    func numberParticle(number: Int, particle: String) {
        #expect(Korean.ro(number) == particle)
    }

    // MARK: 메모리 창

    @Test func memoryPageShowsAuthorsAndAsks() throws {
        var memory = try memory()
        try memory.setEntry(.project, name: "예시-프로젝트", [.status: "진행"], today: today)
        memory.asks.append(MemoryAsk(kind: .project, name: "예시-프로젝트", missing: [.myRole], at: at("2026-12-03T15:30:00+09:00")))
        try memory.addRule("회의 일시만 알리는 공지는 할 일에서 뺀다.", today: today)
        let page = MemoryPage.make(memory: memory)

        #expect(page.asksTitle == "확인 요청 3건")
        #expect(page.asks.map(\.line) == ["김예시 님의 직책 (다른 값을 봄)", "천예시 님의 소속과 직책", "예시-프로젝트에서 내 역할"])
        #expect(page.rules == [MemoryPage.Rule(number: 1, text: "회의 일시만 알리는 공지는 할 일에서 뺀다.")])
        #expect(page.counts == [.person: 2, .project: 1, .term: 0])
        let people = try #require(page.entries[.person])
        #expect(people.map(\.name) == ["김예시", "박예시"])
        #expect(people.map(\.badge) == ["직접 입력", "브리핑 기록 · 메일"])
        #expect(people.map(\.detail) == ["QA팀 · 파트장", "예시 운영팀 · 직책 모름"])
        #expect(page.entries[.project]?.first?.detail == "진행 · 내 역할 모름")
        #expect(page.briefingEntryCount == 1)
        // 고치기 폼은 그 종류의 칸을 모두 보여 주고, 상태는 고른다.
        let form = try #require(page.entries[.project]?.first?.form)
        #expect(form.fields.map(\.field) == [.status, .myRole, .note])
        #expect(form.fields[0].choices == ["진행", "관찰", "종료"])
    }

    @Test(arguments: [
        (MemoryAsk(kind: .person, name: "천예시", missing: [.team], at: Date()), "천예시 님은 어느 팀인가요?", "천예시 님의 소속"),
        (MemoryAsk(kind: .person, name: "천예시", missing: [.role], at: Date()), "천예시 님은 어떤 역할을 하나요?", "천예시 님의 직책"),
        (MemoryAsk(kind: .project, name: "예시-프로젝트", missing: [.status, .myRole], at: Date()), "예시-프로젝트의 상태와 내 역할을 알려 주세요", "예시-프로젝트의 상태와 내 역할"),
        (MemoryAsk(kind: .project, name: "예시-프로젝트", missing: [.status], at: Date()), "예시-프로젝트의 지금 상태를 알려 주세요", "예시-프로젝트의 상태"),
        (MemoryAsk(kind: .project, name: "예시-프로젝트", seen: [.status: "종료"], at: Date()), "예시-프로젝트의 상태가 맞는지 확인해 주세요", "예시-프로젝트의 상태 (다른 값을 봄)"),
        (MemoryAsk(kind: .term, name: "DA", missing: [.note], at: Date()), "용어 DA의 뜻을 알려 주세요", "용어 DA의 뜻"),
    ])
    func askWording(ask: MemoryAsk, question: String, line: String) {
        #expect(MemoryCopy.question(ask) == question)
        #expect(MemoryCopy.askLine(ask) == line)
    }

    @Test func aGuessIsPrefilledAndMarkedUntilChanged() {
        let ask = MemoryAsk(
            kind: .person, name: "천예시", missing: [.team, .role], guess: [.team: "모바일팀"], guessSource: .chat, at: Date()
        )
        let form = AnswerForm.answering(ask, current: nil)
        #expect(form.fields.map(\.initial) == ["모바일팀", ""])
        #expect(form.fields.map(\.guessNote) == ["브리핑 추정 · 메신저", nil])
        #expect(form.fields[0].showsGuess(for: "모바일팀"))
        #expect(!form.fields[0].showsGuess(for: "모바일"))
        #expect(!form.fields[1].showsGuess(for: ""))
        // 추정이 미리 채워져 있으면 그대로 저장할 수 있다.
        #expect(AnswerForm.answers(Dictionary(uniqueKeysWithValues: form.fields.map { ($0.field, $0.initial) }), keepingBlanks: false) == [.team: "모바일팀"])
    }

    @Test func answersKeepOrDropBlanks() {
        let values: [MemoryField: String] = [.team: " QA팀 ", .role: "  "]
        #expect(AnswerForm.answers(values, keepingBlanks: false) == [.team: "QA팀"])
        #expect(AnswerForm.answers(values, keepingBlanks: true) == [.team: "QA팀", .role: ""])
    }
}
