// Author: JunyoungJung · 2026-12-02
import DooraySync
import Foundation
import Testing
@testable import Briefing

/// 메모리가 AI 실행에 들어가고 나오는 길: 맥락(`WorkContext`), 답의 `memory` 제안과 `coverage.excluded`,
/// 감시기가 전체 브리핑의 제안만 보태는 것.
@Suite struct MemoryAnswerTests {
    static func fullInput() throws -> BriefingInput {
        try BriefingInput.decode(from: Data(contentsOf: fixturesRoot.appending(path: "eval/full.json")))
    }

    static func answer(_ name: String) throws -> Answer {
        try Answer.decode(Data(contentsOf: fixturesRoot.appending(path: "answers/\(name)"))).get()
    }

    /// 실제 평가 사례가 입력으로 읽힌다. `rule`은 판단 규칙 사례로 메일 넷이 더 있다.
    @Test(arguments: ["basic", "full", "rule"])
    func evalCasesDecode(name: String) throws {
        let input = try BriefingInput.decode(from: Data(contentsOf: fixturesRoot.appending(path: "eval/\(name).json")))
        #expect(input.context.rules == ["필요한 사람만 신청하면 되는 공지는 할 일에서 뺀다"])
        if name == "rule" {
            #expect(input.mail?.messages.count == 4)
            #expect(input.kind == .full)
        }
    }

    @Test func theFullAnswerCarriesAMemoryProposal() throws {
        let input = try Self.fullInput()
        let checked = try Self.answer("full-memory.json").briefing(for: input, runner: .claude, createdAt: input.now)
        let expected = MemoryProposal(
            facts: [
                .init(kind: .person, name: "최예시", fields: [.role: "QA 담당"], source: "task"),
                .init(kind: .term, name: "DO", fields: [.note: "Device Owner"], source: "chat"),
            ],
            asks: [
                // 모르는 칸 이름(`rank`)의 추정은 그 추정만 버린다.
                .init(kind: .person, name: "천예시", missing: [.team, .role], guess: [.team: "모바일팀"], source: "chat"),
                // 추정이 생기기 전 모양(`guess`·`source` 없음)도 읽는다.
                .init(kind: .term, name: "DA", missing: [.note]),
            ]
        )
        #expect(checked.memory == .proposal(expected))
        // 없는 규칙 번호와 빈 요약은 버린다.
        #expect(checked.briefing.coverage.excluded == [RuleExclusion(rule: 1, summary: "테스트 계정 이용권 신청 공지")])
        #expect(checked.briefing.todos.count == 1)
    }

    @Test func realtimeNeverLearns() throws {
        let full = try Self.fullInput()
        let realtime = BriefingInput(
            kind: .realtime, now: full.now, timeZone: full.timeZone, context: full.context,
            messenger: full.messenger, tasks: full.tasks, slack: nil
        )
        let checked = try Self.answer("full-memory.json").briefing(for: realtime, runner: .claude, createdAt: full.now)
        #expect(checked.memory == nil)
        #expect(checked.briefing.coverage.excluded.isEmpty)
    }

    @Test func aBrokenProposalKeepsTheBriefing() throws {
        let input = try Self.fullInput()
        let checked = try Self.answer("full-memory-unreadable.json").briefing(for: input, runner: .claude, createdAt: input.now)
        #expect(checked.memory == .unreadable)
        #expect(checked.briefing.todos.count == 1)
    }

    @Test func answersBeforeMemoryStillDecode() throws {
        let input = try RunnerAnswerTests.basicInput()
        let checked = try Self.answer("realtime-basic.json").briefing(for: input, runner: .claude, createdAt: input.now)
        #expect(checked.memory == nil)
        #expect(checked.briefing.coverage.excluded.isEmpty)
        let full = try Self.fullInput()
        #expect(try Self.answer("watch-full.json").briefing(for: full, runner: .claude, createdAt: full.now).memory == nil)
    }

    @Test func theSchemaAsksForMemoryAndExclusions() throws {
        let schemaFile = try #require(Prompt.schemaFile)
        let schema = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: schemaFile)) as? [String: Any])
        #expect((schema["required"] as? [String]) == ["todos", "handled", "digests", "coverage", "memory"])
        let properties = try #require(schema["properties"] as? [String: Any])
        let coverage = try #require(properties["coverage"] as? [String: Any])
        #expect((coverage["required"] as? [String]) == ["slack", "notes", "excluded"])
        let memory = try #require((properties["memory"] as? [String: Any])?["anyOf"] as? [[String: Any]])
        #expect((memory[0]["required"] as? [String]) == ["people", "projects", "terms", "asks"])
        #expect(memory[1]["type"] as? String == "null")
        let full = try #require(Prompt.instructions(for: .full))
        #expect(full.contains("## 메모리에 보태기"))
        #expect(try #require(Prompt.instructions(for: .realtime)).contains("`memory`는 null이다"))
    }

    @Test func workContextCarriesTheMemory() throws {
        let day = LocalDay("2026-12-02")!
        var memory = Memory()
        try memory.setMe([.name: "예전 이름", .team: "예시개발팀", .role: "iOS 개발", .focus: "결제 화면 개편"])
        try memory.setEntry(.person, name: "김예시", [.team: "예시개발팀", .role: "팀장", .note: "직속 상사"], today: day)
        try memory.setEntry(.project, name: "예시-앱-개편", [.status: "진행", .myRole: "iOS 담당"], today: day)
        try memory.setEntry(.term, name: "DO", [.note: "Device Owner"], today: day)
        try memory.addRule("필요한 사람만 신청하면 되는 공지는 할 일에서 뺀다", today: day)
        memory.asks = [MemoryAsk(kind: .person, name: "천예시", missing: [.team], at: Date())]

        let context = WorkContext(memory: memory, myName: "홍길동", slackWorkspace: "example")
        #expect(context.me == WorkContext.Me(name: "홍길동", team: "예시개발팀", role: "iOS 개발", focus: "결제 화면 개편"))
        #expect(context.people == [WorkContext.Person(name: "김예시", team: "예시개발팀", role: "팀장", note: "직속 상사")])
        #expect(context.projects == [WorkContext.Project(name: "예시-앱-개편", status: "진행", myRole: "iOS 담당")])
        #expect(context.terms == [WorkContext.Term(name: "DO", note: "Device Owner")])
        #expect(context.rules == ["필요한 사람만 신청하면 되는 공지는 할 일에서 뺀다"])
        #expect(context.slackWorkspace == "example")
        // 확인 요청은 판단에 쓰지 않으므로 넣지 않는다.
        let full = try Self.fullInput()
        let input = BriefingInput(kind: .full, now: full.now, timeZone: full.timeZone, context: context, messenger: nil, tasks: nil, slack: nil)
        let text = String(decoding: try input.json(), as: UTF8.self)
        #expect(text.contains(#""terms":[{"name":"DO","note":"Device Owner"}]"#))
        #expect(!text.contains("천예시"))
        #expect(try BriefingInput.decode(from: input.json()) == input)

        // Dooray 이름을 모르면 기존 메모리의 이름을 쓰고, 아무것도 없으면 나를 넣지 않는다.
        #expect(WorkContext(memory: memory, myName: "", slackWorkspace: "").me?.name == "예전 이름")
        #expect(WorkContext(memory: Memory(), myName: "", slackWorkspace: "").me == nil)
    }
}

@MainActor
@Suite struct WatcherMemoryTests {
    static let proposal = MemoryProposal(
        facts: [.init(kind: .person, name: "이동료", fields: [.team: "QA팀"], source: "chat")],
        asks: [.init(kind: .term, name: "DA", missing: [.note])]
    )

    @Test func theFullBriefingLearnsAndTheNextRunReadsIt() async throws {
        let harness = try WatchHarness(at: "2026-12-02T09:29:00+09:00")
        harness.fullOn = true
        let memory = harness.useMemory()
        try await memory.update { memory throws(MemoryError) in
            try memory.addRule("회의 일시만 알리는 공지는 할 일에서 뺀다", today: LocalDay("2026-12-02")!)
        }
        await harness.runner.propose(.proposal(Self.proposal))
        await harness.dooray.send("7000", in: "201", at: "2026-12-02T09:20:00+09:00")

        #expect(names(await harness.tick("2026-12-02T09:30:00+09:00")) == ["fullStarted", "deliveredFull(1)"])
        let stored = try await harness.stored()
        #expect(stored.last?.coverage.memory == MemoryNote(learned: [.person: 1], asked: ["용어 DA — 뜻 모름"], waiting: 1))
        let learned = try await memory.load()
        #expect(learned.people["이동료"] == MemoryEntry(fields: [.team: "QA팀"], author: .briefing(source: .chat), at: LocalDay("2026-12-02")!))
        #expect(learned.asks.first?.at == at("2026-12-02T09:30:00+09:00"))

        // 첫 실행의 맥락에는 사용자가 넣은 규칙과 Dooray 이름이, 다음 실행에는 브리핑이 보탠 사람이 있다.
        let inputs = await harness.runner.inputs
        #expect(inputs[0].context.rules == ["회의 일시만 알리는 공지는 할 일에서 뺀다"])
        #expect(inputs[0].context.me?.name == "김담당")
        #expect(inputs[0].context.people.isEmpty)

        await harness.dooray.send("7001", in: "201", at: "2026-12-02T09:31:30+09:00")
        await harness.tick("2026-12-02T09:32:00+09:00")
        // 전체 브리핑 뒤 대기 시간(5분)이 지나야 실시간 브리핑이 돈다.
        await harness.tick("2026-12-02T09:36:00+09:00")
        let next = try #require(await harness.runner.inputs.last)
        #expect(next.kind == .realtime)
        #expect(next.context.people == [WorkContext.Person(name: "이동료", team: "QA팀")])
    }

    @Test func realtimeIgnoresAProposal() async throws {
        let harness = try WatchHarness()
        let memory = harness.useMemory()
        await harness.runner.propose(.proposal(Self.proposal))
        await harness.tick("2026-12-02T10:00:00+09:00")
        await harness.dooray.send("7000", in: "201", at: "2026-12-02T10:00:30+09:00")
        #expect(names(await harness.tick("2026-12-02T10:01:00+09:00")) == ["detected(1)", "runStarted(1)", "delivered(1)"])
        #expect(try await memory.load() == Memory())
        #expect(try await harness.stored().last?.coverage.memory == nil)
    }

    @Test func aRefusedProposalIsShownAndChangesNothing() async throws {
        let harness = try WatchHarness(at: "2026-12-02T09:29:00+09:00")
        harness.fullOn = true
        let memory = harness.useMemory()
        let secret = MemoryProposal(facts: [.init(kind: .term, name: "공용 계정", fields: [.note: "비밀번호는 1234"], source: "chat")])
        await harness.runner.propose(.proposal(secret))
        #expect(names(await harness.tick("2026-12-02T09:30:00+09:00")) == ["fullStarted", "deliveredFull(0)"])
        #expect(try await harness.stored().last?.coverage.memory == MemoryNote(refused: "계정·비밀번호로 보이는 내용은 기록하지 않습니다."))
        #expect(try await memory.load() == Memory())
    }
}
