// Author: JunyoungJung · 2026-12-09
import DooraySync
import Foundation
import Testing
@testable import Briefing

/// 사람 이름별로 정해 둔 답을 돌려주고, 받은 요청을 기록하는 소속 추정기. 정해 두지 않은 사람은 실패다.
actor FakeTeamGuesser: TeamGuessing {
    private(set) var requests: [TeamGuessRequest] = []
    private var answers: [String: TeamGuessAnswer] = [:]

    func answer(_ person: String, _ answer: TeamGuessAnswer) {
        answers[person] = answer
    }

    func guessTeams(_ requests: [TeamGuessRequest]) async -> [String: Result<TeamGuessAnswer, JevFailure>] {
        self.requests += requests
        var results: [String: Result<TeamGuessAnswer, JevFailure>] = [:]
        for request in requests {
            results[request.person] = answers[request.person].map { .success($0) } ?? .failure(.network)
        }
        return results
    }
}

private let now = at("2026-12-02T09:30:00+09:00")
private let today = LocalDay("2026-12-02")!

/// 김예시(QA팀)·박예시(모바일팀)와 내 팀(앱개발팀)을 아는 메모리.
private func knownTeams() throws -> Memory {
    var memory = Memory()
    try memory.setMe([.name: "김담당", .team: "앱개발팀"])
    try memory.setEntry(.person, name: "김예시", [.team: "QA팀"], today: today)
    try memory.setEntry(.person, name: "박예시", [.team: "모바일팀"], today: today)
    return memory
}

private func chat(_ id: String, from sender: String, in room: String = "모바일 방", at time: String = "2026-12-02T09:10:00+09:00", text: String) -> ChatMessage {
    ChatMessage(roomID: "301", id: id, sentAt: at(time), roomKind: .group, roomTitle: room, sender: .member(name: sender, isMe: sender == "김담당"), text: text)
}

private func input(_ messages: [ChatMessage], tasks: [TaskChange] = []) -> BriefingInput {
    BriefingInput(
        kind: .full, now: now, timeZone: seoul, context: WorkContext(memory: Memory(), myName: "김담당", slackWorkspace: ""),
        messenger: MessengerScan(messages: messages, checked: [:], roomCount: 1, faults: 0, gaps: 0, unidentified: 0),
        tasks: TaskScan(tasks: tasks, others: [], projectCount: 1, issues: [], since: now, checkedAt: now),
        slack: nil
    )
}

@Suite struct TeamGuessRuleTests {
    @Test func onlyPeopleAskedForTheirTeamWithWordsOfTheirOwnAreAsked() throws {
        var memory = try knownTeams()
        memory.asks = [
            MemoryAsk(kind: .person, name: "천예시", missing: [.team, .role], at: now),
            // 소속은 이미 알고 직책만 묻는다.
            MemoryAsk(kind: .person, name: "이예시", missing: [.role], at: now),
            // AI가 이미 추정했다.
            MemoryAsk(kind: .person, name: "최예시", missing: [.team], guess: [.team: "QA팀"], guessSource: .chat, at: now),
            // 이번 입력에 쓴 글이 없다.
            MemoryAsk(kind: .person, name: "정예시", missing: [.team], at: now),
        ]
        let comment = TaskComment(postID: "9", id: "c1", createdAt: at("2026-12-02T09:20:00+09:00"), authorName: "천예시", isMine: false, text: "iOS 빌드는 저희 팀에서 맡을게요")
        let task = TaskChange(
            id: "9", projectID: "1", projectCode: "APP", number: 12, subject: "결제 오류 수정", roles: [.assignee], authorName: "김담당",
            isNew: false, updatedAt: now, dueDate: nil, workflowName: "진행", closed: false, body: nil, comments: [comment]
        )
        let given = input([
            chat("1", from: "천예시", text: "모바일팀 배포 일정 제가 정리할게요"),
            chat("2", from: "이예시", text: "확인했습니다"),
            chat("3", from: "최예시", text: "QA 일정 공유드려요"),
            chat("4", from: "김담당", text: "천예시 님 부탁드려요"),
        ], tasks: [task])

        let requests = TeamGuessRule.requests(memory: memory, input: given, myName: "김담당")
        #expect(requests.map(\.person) == ["천예시"])
        #expect(requests.first?.teams == [
            TeamCandidate(name: "QA팀", members: ["김예시"], isMine: false),
            TeamCandidate(name: "모바일팀", members: ["박예시"], isMine: false),
            TeamCandidate(name: "앱개발팀", members: [], isMine: true),
        ])
        // 그 사람이 쓴 글만 오래된 순으로. 내가 그 사람을 부른 메시지는 넣지 않는다.
        #expect(requests.first?.evidence == [
            TeamEvidence(source: .chat, place: "모바일 방", text: "모바일팀 배포 일정 제가 정리할게요"),
            TeamEvidence(source: .task, place: "APP-12 결제 오류 수정", text: "iOS 빌드는 저희 팀에서 맡을게요"),
        ])
    }

    @Test func withFewerThanTwoTeamsNobodyIsAsked() throws {
        var memory = Memory()
        try memory.setEntry(.person, name: "김예시", [.team: "QA팀"], today: today)
        memory.asks = [MemoryAsk(kind: .person, name: "천예시", missing: [.team], at: now)]
        let given = input([chat("1", from: "천예시", text: "QA 일정 공유드려요")])
        #expect(TeamGuessRule.requests(memory: memory, input: given, myName: "김담당").isEmpty)
    }

    @Test func evidenceKeepsOnlyTheLatestItems() {
        let messages = (0..<12).map { chat("\($0)", from: "천예시", at: String(format: "2026-12-02T09:%02d:00+09:00", $0), text: "메시지 \($0)") }
        let evidence = TeamGuessRule.evidence(by: "천예시", in: input(messages))
        #expect(evidence.map(\.text) == (4..<12).map { "메시지 \($0)" })
    }

    @Test(arguments: [
        // 근거, 가장 높은 팀의 확률, 추정
        (0.9, 0.8, "모바일팀" as String?),
        (0.7, 0.7, "모바일팀"),
        (0.9, 0.6, nil),
        (0.6, 0.95, nil),
        (0.2, 0.99, nil),
    ])
    func theTableDecidesTheGuess(evidence: Double, best: Double, expected: String?) {
        let answer = TeamGuessAnswer(teams: ["모바일팀": best, "QA팀": 1 - best], evidenceShowsTeam: evidence)
        #expect(TeamGuessRule.team(from: answer) == expected)
    }

    @Test func theSourceIsWhereMostEvidenceWasSeen() {
        let chatItem = TeamEvidence(source: .chat, place: "", text: "")
        let taskItem = TeamEvidence(source: .task, place: "", text: "")
        let request = { (items: [TeamEvidence]) in TeamGuessRequest(person: "천예시", teams: [], evidence: items) }
        #expect(TeamGuessRule.source(of: request([chatItem, taskItem])) == .chat)
        #expect(TeamGuessRule.source(of: request([chatItem, taskItem, taskItem])) == .task)
    }

    @Test func anOfferedGuessFillsOnlyAnEmptyMissingField() throws {
        var memory = Memory(asks: [MemoryAsk(kind: .person, name: "천예시", missing: [.team, .role], guess: [.role: "파트장"], guessSource: .task, at: now)])
        let topic = MemoryTopic(kind: .person, name: "천예시")
        // 출처가 다르면 한 확인 요청에 두 출처가 섞이므로 보태지 않는다.
        let otherSource = memory.offerGuess(topic, field: .team, value: "모바일팀", source: .chat)
        let sameSource = memory.offerGuess(topic, field: .team, value: "모바일팀", source: .task)
        let alreadyGuessed = memory.offerGuess(topic, field: .team, value: "QA팀", source: .task)
        let noAsk = memory.offerGuess(MemoryTopic(kind: .person, name: "없는 사람"), field: .team, value: "QA팀", source: .chat)
        #expect([otherSource, sameSource, alreadyGuessed, noAsk] == [false, true, false, false])
        #expect(memory.asks.first?.guess == [.team: "모바일팀", .role: "파트장"])
    }
}

@Suite struct JevTeamGuessClientTests {
    private static let request = TeamGuessRequest(
        person: "천예시",
        teams: [TeamCandidate(name: "QA팀", members: ["김예시"], isMine: false), TeamCandidate(name: "앱개발팀", members: [], isMine: true)],
        evidence: [TeamEvidence(source: .chat, place: "모바일 방", text: "배포 일정 제가 정리할게요"), TeamEvidence(source: .chat, place: "", text: "넵")]
    )

    @Test func theRequestAsksAChoiceAndItsCompanionNoul() throws {
        let json = JevClient.teamRequestJSON(Self.request)
        #expect(json["model"] as? String == "jev-1.14.0")
        let state = try #require(json["state"] as? [String: Any])
        #expect(state["person"] as? String == "천예시")
        let evidence = try #require(state["evidence"] as? [[String: String]])
        // 이름이 없는 곳은 `place`를 넣지 않는다.
        #expect(evidence == [["source": "메신저", "place": "모바일 방", "text": "배포 일정 제가 정리할게요"], ["source": "메신저", "text": "넵"]])
        let questions = try #require(json["questions"] as? [String: [String: Any]])
        #expect(questions["team"]?["type"] as? String == "choice")
        #expect(questions["team"]?["criteria"] as? [String: String] == [
            "QA팀": "이 팀으로 알려진 사람: 김예시.",
            "앱개발팀": "사용자 본인이 속한 팀.",
        ])
        #expect(questions["evidence_shows_team"]?["type"] as? String == "noul")
        let noul = try #require(questions["evidence_shows_team"]?["instructions"] as? String)
        #expect(noul.hasSuffix("팀: QA팀, 앱개발팀"))
    }

    @Test func theAnswerReadsEveryTeamAndTheNoul() {
        let body = Data(#"{"model":"jev-1.14.0","answers":{"team":{"type":"choice","choice":"QA팀","confidence":0.8,"probabilities":{"QA팀":0.9,"앱개발팀":0.1}},"evidence_shows_team":{"type":"noul","noul":0.75}}}"#.utf8)
        let read = JevClient.teamAnswer(status: 200, body: body, teams: ["QA팀", "앱개발팀"])
        #expect(read == .success(TeamGuessAnswer(teams: ["QA팀": 0.9, "앱개발팀": 0.1], evidenceShowsTeam: 0.75)))
        // 물은 팀의 확률이 빠지면 해석 실패다.
        #expect(JevClient.teamAnswer(status: 200, body: body, teams: ["QA팀", "모바일팀"]) == .failure(.unreadable))
        #expect(JevClient.teamAnswer(status: 401, body: Data(), teams: ["QA팀"]) == .failure(.keyRejected(status: 401)))
    }

    @Test func everyPersonIsSentWithTheKey() async throws {
        let body = Data(#"{"answers":{"team":{"probabilities":{"QA팀":0.2,"앱개발팀":0.8}},"evidence_shows_team":{"noul":0.9}}}"#.utf8)
        let transport = FixtureJevTransport { _ in (200, body) }
        let client = JevClient(key: { JevAPIKey("ts-test-key-123") }, transport: transport)
        let results = await client.guessTeams([Self.request])
        #expect(results["천예시"] == .success(TeamGuessAnswer(teams: ["QA팀": 0.2, "앱개발팀": 0.8], evidenceShowsTeam: 0.9)))
        let sent = await transport.sent
        #expect(sent.count == 1)
        #expect(sent.first?.headers["Authorization"] == "Bearer ts-test-key-123")

        let keyless = JevClient(key: { nil }, transport: transport)
        #expect(await keyless.guessTeams([Self.request])["천예시"] == .failure(.missingKey))
    }
}

@MainActor
@Suite struct WatcherTeamGuessTests {
    /// 전체 브리핑이 천예시의 소속을 묻고, 천예시가 이번 입력에 메시지를 보낸 하네스.
    private func harness(jevEnabled: Bool) async throws -> (WatchHarness, MemoryStore, FakeTeamGuesser) {
        let harness = try WatchHarness(at: "2026-12-02T09:29:00+09:00")
        harness.fullOn = true
        harness.settings.realtime.jevEnabled = jevEnabled
        let memory = harness.useMemory()
        let guesser = harness.useTeamGuesser()
        try await memory.update { memory throws(MemoryError) in
            try memory.setEntry(.person, name: "김예시", [.team: "QA팀"], today: today)
            try memory.setEntry(.person, name: "박예시", [.team: "모바일팀"], today: today)
        }
        await harness.runner.propose(.proposal(MemoryProposal(asks: [.init(kind: .person, name: "천예시", missing: [.team, .role])])))
        await harness.dooray.send("7000", in: "201", at: "2026-12-02T09:20:00+09:00", from: "천예시", text: "모바일팀 배포 일정 제가 정리할게요")
        await guesser.answer("천예시", TeamGuessAnswer(teams: ["모바일팀": 0.85, "QA팀": 0.15], evidenceShowsTeam: 0.8))
        return (harness, memory, guesser)
    }

    @Test func aConfidentJevAnswerBecomesTheTeamGuess() async throws {
        let (harness, memory, guesser) = try await harness(jevEnabled: true)
        #expect(names(await harness.tick("2026-12-02T09:30:00+09:00")).first == "fullStarted")
        #expect(await guesser.requests.map(\.person) == ["천예시"])
        let ask = try #require(try await memory.load().asks.first)
        #expect(ask.guess == [.team: "모바일팀"])
        #expect(ask.guessSource == .chat)
        // 추정은 기록하지 않는다.
        #expect(try await memory.load().people["천예시"] == nil)
    }

    @Test func withJevOffNobodyIsAsked() async throws {
        let (harness, memory, guesser) = try await harness(jevEnabled: false)
        await harness.tick("2026-12-02T09:30:00+09:00")
        #expect(await guesser.requests.isEmpty)
        #expect(try await memory.load().asks.first?.guess == [:])
    }
}
