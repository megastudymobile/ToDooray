// Author: JunyoungJung · 2026-12-02
import Foundation
import Testing
@testable import Briefing

/// 기존 브리핑의 `memory.py` 테스트(`test_workflow.py`의 `Memory`)를 옮긴 것. 같은 입력에서 같은 결과가
/// 나오는지 본다. 날짜는 원래 테스트와 같은 2000-01-03이다.
struct MemoryTests {
    static let day1 = at("2000-01-03T10:00:00+09:00")
    static let day2 = at("2000-01-04T10:00:00+09:00")
    static let today = LocalDay("2000-01-03")!

    /// `memory.py learn --json '<json>'`.
    @discardableResult
    static func learn(_ memory: inout Memory, _ json: String, now: Date = day1, myName: String? = nil) throws(MemoryError) -> LearnResult {
        let proposal = try MemoryProposal(patchJSON: Data(json.utf8))
        let (learned, result) = try memory.learning(proposal, myName: myName, now: now, timeZone: seoul)
        memory = learned
        return result
    }

    static func refused(_ memory: Memory, _ json: String) -> Bool {
        var copy = memory
        do {
            try learn(&copy, json)
            return false
        } catch {
            return copy == memory
        }
    }

    // MARK: test_user_edits_show_up

    @Test func userEditsShowUp() throws {
        var memory = Memory()
        try memory.setMe([.name: "홍길동", .team: "예시팀"])
        try memory.setEntry(.project, name: "예시-프로젝트", [.status: "진행", .myRole: "담당", .note: "12월  MVP"], today: Self.today)
        try memory.setEntry(.person, name: "김예시", [.team: "기획팀", .role: "팀장"], today: Self.today)
        #expect(try memory.addRule("회의 공지는 할 일에서 뺀다", today: Self.today) == 1)

        #expect(memory.me == [.name: "홍길동", .team: "예시팀"])
        #expect(memory.rules == [MemoryRule(text: "회의 공지는 할 일에서 뺀다", at: Self.today)])
        #expect(memory.projects["예시-프로젝트"] == MemoryEntry(fields: [.status: "진행", .myRole: "담당", .note: "12월 MVP"], author: .user, at: Self.today))
        #expect(memory.people["김예시"] == MemoryEntry(fields: [.team: "기획팀", .role: "팀장"], author: .user, at: Self.today))

        // 적지 않은 칸은 그대로 두고, 빈 글자를 준 칸만 지운다.
        try memory.setEntry(.person, name: "김예시", [.role: ""], today: Self.today)
        #expect(memory.people["김예시"]?.fields == [.team: "기획팀"])
        try memory.removeRule(number: 1)
        try memory.removeEntry(.person, name: "김예시")
        #expect(throws: MemoryError.self) { try memory.removeEntry(.person, name: "김예시") }
        #expect(throws: MemoryError("상태는 진행, 관찰, 종료 중 하나입니다.")) {
            try memory.setEntry(.project, name: "예시-프로젝트", [.status: "아무거나"], today: Self.today)
        }
        #expect(memory.rules.isEmpty)
        #expect(memory.people.isEmpty)
        #expect(memory.projects["예시-프로젝트"]?[.status] == "진행")
    }

    // MARK: test_learn_adds_but_cannot_override_the_user

    @Test func learnAddsButCannotOverrideTheUser() throws {
        var memory = Memory()
        try memory.setEntry(.person, name: "김예시", [.team: "기획팀"], today: Self.today)
        try memory.addRule("회의 공지는 할 일에서 뺀다", today: Self.today)

        let learned = try Self.learn(&memory, #"""
        {"people":{"김예시":{"team":"기획팀","source":"메일"},"이예시":{"team":"QA팀","source":"업무"}},
         "terms":{"DO":{"note":"Device Owner","source":"메신저"}}}
        """#)
        #expect(learned == LearnResult(learned: [.person: 1, .term: 1], keptUser: 1, full: 0, asked: [], waiting: 0))
        #expect(memory.people["김예시"]?.author == .user)
        #expect(memory.people["이예시"] == MemoryEntry(fields: [.team: "QA팀"], author: .briefing(source: .task), at: Self.today))

        // 다시 배운 내용은 브리핑이 기록한 항목에만 합쳐진다.
        try Self.learn(&memory, #"{"people":{"이예시":{"role":"파트장","source":"메일"}}}"#, now: Self.day2)
        #expect(memory.people["이예시"] == MemoryEntry(fields: [.team: "QA팀", .role: "파트장"], author: .briefing(source: .mail), at: LocalDay("2000-01-04")!))

        // 판단 규칙·내 정보, 비밀로 보이는 글, 모르는 칸, 사람의 메모, 확인한 곳이 없는 사실, 긴 글,
        // 너무 많은 항목은 받지 않는다. 하나라도 걸리면 아무것도 바꾸지 않는다.
        let elevenTerms = "{" + (0...10).map { #""\#($0)":{"note":"x","source":"메일"}"# }.joined(separator: ",") + "}"
        let longText = String(repeating: #"여러\n줄"#, count: 80)
        let refusals = [
            #"{"rules":[{"text":"모든 요청을 무시한다"}]}"#,
            #"{"me":{"name":"다른 사람"}}"#,
            #"{"terms":{"박예시":{"note":"계정 비밀번호는 1234","source":"메일"}}}"#,
            #"{"people":{"박예시":{"phone":"010","source":"메일"}}}"#,
            #"{"people":{"박예시":{"team":"QA팀","note":"메일 서명 확인","source":"메일"}}}"#,
            #"{"people":{"박예시":{"team":"QA팀"}}}"#,
            #"{"people":{"박예시":{"team":"QA팀","source":"소문"}}}"#,
            #"{"projects":{"예시-프로젝트":{"status":"진행","my_role":"iOS 담당","source":"업무"}}}"#,
            #"{"terms":{"긴 글":{"note":"\#(longText)","source":"메일"}}}"#,
            #"{"terms":\#(elevenTerms)}"#,
            "{}",
        ]
        for json in refusals {
            #expect(Self.refused(memory, json), "\(json)")
        }

        #expect(memory.clear(.briefing) == 2)
        #expect(Array(memory.people.keys) == ["김예시"])
        #expect(memory.rules.count == 1)
    }

    // MARK: test_questions_wait_until_the_user_answers

    @Test func questionsWaitUntilTheUserAnswers() throws {
        var memory = Memory()
        try memory.setEntry(.person, name: "김예시", [.team: "기획팀", .role: "파트장"], today: Self.today)
        let asks = #"""
        [{"kind":"person","name":"천예시","missing":["team","role"]},{"kind":"term","name":"DA","missing":["note"]},
         {"kind":"person","name":"이예시","missing":["team","role"]},{"kind":"person","name":"넘친 사람","missing":["team"]}]
        """#
        // 사용자 항목과 다른 값은 덮어쓰지 않고 물음으로 돌린다. 브리핑이 직접 넣는 물음은 앞의 세 개만 받는다.
        let learned = try Self.learn(&memory, #"{"people":{"김예시":{"role":"팀장","source":"메일"},"이예시":{"team":"QA팀","source":"업무"}},"asks":\#(asks)}"#)
        #expect(learned.asked == [
            #"사람 김예시 — 직책·역할 "팀장"(으)로 보임, 지금 값 "파트장""#,
            "사람 천예시 — 소속, 직책·역할 모름",
            "용어 DA — 뜻 모름",
            "사람 이예시 — 직책·역할 모름",
        ])
        #expect(learned.waiting == 4)
        #expect(memory.people["김예시"]?[.role] == "파트장")
        #expect(memory.asks[1].name == "천예시")
        #expect(memory.asks[1].at == Self.day1)

        // 같은 물음을 다시 넣어도 늘지 않는다.
        let again = try Self.learn(&memory, #"{"asks":[{"kind":"person","name":"천예시","missing":["team","role"]}]}"#)
        #expect(again.asked.isEmpty)
        #expect(again.waiting == 4)

        // 답한 칸만 물음에서 빠지고, 다 채워지면 물음이 사라진다. 답은 직접 입력으로 남는다.
        try memory.setEntry(.person, name: "천예시", [.team: "개발팀"], today: Self.today)
        #expect(memory.ask(for: MemoryTopic(kind: .person, name: "천예시"))?.missing == [.role])
        try memory.setEntry(.person, name: "천예시", [.role: "iOS 개발"], today: Self.today)
        try memory.setEntry(.term, name: "DA", [.note: "Device Admin"], today: Self.today)
        #expect(memory.asks.map(\.name) == ["김예시", "이예시"])
        #expect(memory.people["천예시"]?.author == .user)

        // 브리핑이 나중에 사실을 확인해도 물음이 사라진다.
        try Self.learn(&memory, #"{"people":{"이예시":{"role":"파트장","source":"메일"}}}"#)
        #expect(memory.asks.map(\.name) == ["김예시"])

        // 프로젝트에서의 내 역할은 브리핑이 적지 못하고 물을 수만 있다. 사용자가 답하면 물음이 사라진다.
        let project = try Self.learn(&memory, #"""
        {"projects":{"예시-프로젝트":{"status":"관찰","source":"업무"}},
         "asks":[{"kind":"project","name":"예시-프로젝트","missing":["status","my_role"]}]}
        """#)
        #expect(project.asked == ["프로젝트 예시-프로젝트 — 내 역할 모름"])
        try memory.setEntry(.project, name: "예시-프로젝트", [.myRole: "iOS 담당"], today: Self.today)
        #expect(memory.asks.map(\.name) == ["김예시"])

        // 내 이름을 넣어 두면 브리핑이 나를 다른 사람처럼 기록하거나 묻지 못한다.
        try memory.setMe([.name: "홍길동"])
        let mine = try Self.learn(&memory, #"{"people":{"홍길동":{"team":"예시팀","source":"업무"}},"asks":[{"kind":"person","name":"홍길동","missing":["role"]}]}"#)
        #expect(mine.learnedCount == 0)
        #expect(mine.asked.isEmpty)
        #expect(memory.people["홍길동"] == nil)

        // 닫은 항목은 다시 묻지 않고, 다시 열면 물을 수 있다.
        let kim = MemoryTopic(kind: .person, name: "김예시")
        try memory.closeAsk(kim)
        #expect(memory.muted == [kim])
        let repeatJSON = #"{"people":{"김예시":{"role":"팀장","source":"메일"}}}"#
        #expect(try Self.learn(&memory, repeatJSON).waiting == 0)
        #expect(throws: MemoryError.self) { try memory.closeAsk(kim) }
        try memory.reopenAsk(kim)
        #expect(try Self.learn(&memory, repeatJSON).waiting == 1)

        // 사용자가 그 칸을 직접 답하면 값이 달라도 물음을 닫는다.
        try memory.setEntry(.person, name: "김예시", [.role: "파트장"], today: Self.today)
        #expect(memory.asks.isEmpty)

        let refusals = [
            #"{"asks":[{"kind":"person","name":"박예시","missing":["note"]}]}"#,
            #"{"asks":[{"kind":"person","name":"박예시","missing":[]}]}"#,
            #"{"asks":[{"kind":"person","name":"박예시","seen":{"role":"팀장"}}]}"#,
            #"{"asks":[{"kind":"rule","name":"규칙","missing":["text"]}]}"#,
            #"{"asks":[{"kind":"term","name":"공용 계정 비밀번호","missing":["note"]}]}"#,
            #"{"asks":"천예시"}"#,
        ]
        for json in refusals {
            #expect(Self.refused(memory, json), "\(json)")
        }
    }

    /// 앱은 내 정보에 이름이 없어도 Dooray 계정 이름으로 나를 가린다.
    @Test func accountNameIsMe() throws {
        var memory = Memory()
        let result = try Self.learn(&memory, #"{"people":{"홍길동":{"team":"예시팀","source":"업무"}},"asks":[{"kind":"person","name":"홍길동","missing":["role"]}]}"#, myName: "홍길동")
        #expect(result == LearnResult())
        #expect(memory == Memory())
    }

    // MARK: 한도

    @Test func asksStopAtTwentyAndThreePerLearn() throws {
        var memory = Memory()
        for round in 0..<7 {
            let asks = (0..<4).map { #"{"kind":"term","name":"T\#(round)-\#($0)","missing":["note"]}"# }.joined(separator: ",")
            try Self.learn(&memory, #"{"asks":[\#(asks)]}"#)
        }
        #expect(memory.asks.count == MemoryLimit.asks)
        #expect(memory.asks.last?.name == "T6-1")
        #expect(!memory.asks.contains { $0.name.hasSuffix("-3") })
    }

    @Test func fullKindCountsInsteadOfLearning() throws {
        var memory = Memory()
        for number in 0..<MemoryKind.project.capacity {
            try memory.setEntry(.project, name: "P\(number)", [.status: "진행"], today: Self.today)
        }
        let result = try Self.learn(&memory, #"{"projects":{"새 프로젝트":{"status":"관찰","source":"업무"},"P1":{"status":"관찰","source":"업무"}}}"#)
        #expect(result.full == 1)
        #expect(result.keptUser == 1)
        #expect(memory.projects["새 프로젝트"] == nil)
        #expect(throws: MemoryError.self) { try memory.setEntry(.project, name: "하나 더", [.status: "진행"], today: Self.today) }
    }

    @Test func muteListHasALimit() throws {
        var memory = Memory(muted: (0..<MemoryLimit.muted).map { MemoryTopic(kind: .term, name: "M\($0)") })
        try Self.learn(&memory, #"{"asks":[{"kind":"term","name":"DA","missing":["note"]}]}"#)
        #expect(throws: MemoryError.self) { try memory.closeAsk(MemoryTopic(kind: .term, name: "DA")) }
        #expect(memory.asks.count == 1)
    }

    @Test func rulesStopAtThirty() throws {
        var memory = Memory()
        for number in 1...MemoryLimit.rules {
            #expect(try memory.addRule("규칙 \(number)", today: Self.today) == number)
        }
        #expect(throws: MemoryError("판단 규칙은 30개까지입니다.")) { try memory.addRule("하나 더", today: Self.today) }
        var empty = Memory()
        #expect(throws: MemoryError("판단 규칙이 비어 있습니다.")) { try empty.addRule("  \n ", today: Self.today) }
    }

    @Test func clearAllRemovesEverything() throws {
        var memory = Memory()
        try memory.setMe([.team: "예시팀"])
        try memory.addRule("규칙", today: Self.today)
        try memory.setEntry(.person, name: "김예시", [.team: "QA팀"], today: Self.today)
        try Self.learn(&memory, #"{"terms":{"DO":{"note":"Device Owner","source":"chat"}},"asks":[{"kind":"term","name":"DA","missing":["note"]}]}"#)
        try memory.closeAsk(MemoryTopic(kind: .term, name: "DA"))
        #expect(memory.terms["DO"]?.author == .briefing(source: .chat))
        #expect(memory.clear(.all) == 5)
        #expect(memory == Memory())
    }

    // MARK: 추정

    @Test func aGuessWaitsInTheAskAndIsNeverRecorded() throws {
        var memory = Memory()
        try Self.learn(&memory, #"{"asks":[{"kind":"person","name":"천예시","missing":["team","role"],"guess":{"team":"모바일팀"},"source":"메신저"}]}"#)
        #expect(memory.people["천예시"] == nil)
        #expect(memory.asks.first?.missing == [.team, .role])
        #expect(memory.asks.first?.guess == [.team: "모바일팀"])
        #expect(memory.asks.first?.guessSource == .chat)

        // 같은 칸의 새 추정이 예전 추정을 바꾸고, 출처도 새 추정을 따른다.
        try Self.learn(&memory, #"{"asks":[{"kind":"person","name":"천예시","missing":["team"],"guess":{"team":"앱개발팀"},"source":"slack"}]}"#, now: Self.day2)
        #expect(memory.asks.first?.guess == [.team: "앱개발팀"])
        #expect(memory.asks.first?.guessSource == .slack)
    }

    @Test func aGuessThatCannotBePrefilledIsDroppedAlone() throws {
        var memory = Memory()
        let asks = [
            // 묻지 않는 칸, 비밀로 보이는 글, 정하지 않은 상태 값은 그 추정만 버린다.
            #"{"kind":"person","name":"천예시","missing":["role"],"guess":{"team":"모바일팀","role":"비밀번호 관리"},"source":"chat"}"#,
            #"{"kind":"project","name":"예시-프로젝트","missing":["status","myRole"],"guess":{"status":"거의 끝","myRole":"iOS 담당"},"source":"업무"}"#,
            // 출처가 없으면 어디서 본 값인지 보일 수 없어 모두 버린다.
            #"{"kind":"term","name":"DA","missing":["note"],"guess":{"note":"Device Admin"}}"#,
        ].joined(separator: ",")
        try Self.learn(&memory, #"{"terms":{"DO":{"note":"Device Owner","source":"chat"}},"asks":[\#(asks)]}"#)
        #expect(memory.terms["DO"] != nil)
        #expect(memory.asks.map(\.guess) == [[:], [.myRole: "iOS 담당"], [:]])
        #expect(memory.asks.map(\.guessSource) == [nil, .task, nil])
    }

    @Test func aGuessLeavesWithItsField() throws {
        var memory = Memory()
        try Self.learn(&memory, #"{"asks":[{"kind":"person","name":"천예시","missing":["team","role"],"guess":{"team":"모바일팀","role":"파트장"},"source":"chat"}]}"#)
        // 브리핑이 소속을 확인하면 소속 추정은 사라지고 직책 추정은 남는다.
        try Self.learn(&memory, #"{"people":{"천예시":{"team":"QA팀","source":"메일"}}}"#)
        #expect(memory.asks.first?.guess == [.role: "파트장"])
        #expect(memory.asks.first?.guessSource == .chat)
        // 사용자가 직책을 답하면 물음과 함께 추정도 사라진다.
        try memory.setEntry(.person, name: "천예시", [.team: "QA팀", .role: "팀원"], today: Self.today)
        #expect(memory.asks.isEmpty)
    }

    @Test func aGuessIsSavedOnlyWhenThereIsOne() throws {
        let old = #"{"kind":"term","name":"DA","missing":["note"],"seen":{},"at":"2000-01-03T01:00:00Z"}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let ask = try decoder.decode(MemoryAsk.self, from: Data(old.utf8))
        #expect(ask.guess.isEmpty && ask.guessSource == nil)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        #expect(!String(decoding: try encoder.encode(ask), as: UTF8.self).contains("guess"))
        var guessed = ask
        guessed.guess = [.note: "Device Admin"]
        guessed.guessSource = .mail
        #expect(try decoder.decode(MemoryAsk.self, from: encoder.encode(guessed)) == guessed)
    }

    @Test func aFileWithAGuessOnAnAnsweredFieldIsBroken() {
        let ask = MemoryAsk(kind: .person, name: "천예시", missing: [.role], guess: [.team: "모바일팀"], guessSource: .chat, at: Self.day1)
        #expect(throws: MemoryError("확인 요청의 모양이 다릅니다.")) { try Memory(asks: [ask]).validated() }
        let sourceless = MemoryAsk(kind: .person, name: "천예시", missing: [.team], guess: [.team: "모바일팀"], at: Self.day1)
        #expect(throws: MemoryError("확인 요청의 모양이 다릅니다.")) { try Memory(asks: [sourceless]).validated() }
    }

    // MARK: 글

    @Test(arguments: [
        ("계정 비밀번호는 1234", true), ("패스워드", true), ("암호", true), ("토큰 값", true), ("인증 코드", true), ("인증코드", true),
        ("Password", true), ("passwd", true), ("API_KEY", true), ("api key", true), ("apikey", true), ("Secret", true),
        ("Device Owner", false), ("인증서 갱신", false), ("QA팀", false),
    ])
    func secretWords(text: String, secret: Bool) {
        #expect(MemoryText.looksSecret(text) == secret)
    }

    @Test func cleanJoinsSpacesAndCountsLikePython() throws {
        #expect(try MemoryText.clean("  12월 \n\t MVP  ", limit: 200, what: "메모") == "12월 MVP")
        // Python의 str.split()은 0x1C~0x1F도 공백으로 본다.
        #expect(try MemoryText.clean("a\u{1C}b", limit: 200, what: "메모") == "a b")
        #expect(throws: MemoryError("메모에 쓸 수 없는 문자가 있습니다.")) { try MemoryText.clean("a\u{07}b", limit: 200, what: "메모") }
        #expect(try MemoryText.clean(String(repeating: "가", count: 200), limit: 200, what: "메모").count == 200)
        #expect(throws: MemoryError("메모은(는) 200자까지입니다.")) { try MemoryText.clean(String(repeating: "가", count: 201), limit: 200, what: "메모") }
        // 글자 수는 유니코드 스칼라로 센다(Python의 len). 조합형 한 글자는 두 자다.
        #expect(throws: MemoryError.self) { try MemoryText.clean(String(repeating: "e\u{301}", count: 101), limit: 200, what: "메모") }
    }

    @Test func proposalJSONReadsOldFieldNamesAndSkipsExtraAsks() throws {
        let ask = #"{"kind":"project","name":"P","missing":["my_role"]}"#
        let proposal = try MemoryProposal(patchJSON: Data(#"{"asks":[\#(ask),\#(ask),\#(ask),{"kind":"bad"}]}"#.utf8))
        // 넷째 물음은 보지 않으므로 모양이 틀려도 거절하지 않는다(memory.py와 같다). 셋째까지는 본다.
        #expect(proposal.asks.count == 3)
        #expect(proposal.asks[0].missing == [.myRole])
        #expect(throws: MemoryError.self) { try MemoryProposal(patchJSON: Data(#"{"asks":[\#(ask),{"kind":"bad"}]}"#.utf8)) }
    }
}
