// Author: JunyoungJung · 2026-12-02
import DooraySync
import Foundation
import Testing
@testable import Briefing

/// 저장해 둔 가상 답 fixture를 경계에서 디코딩하고 `Briefing`으로 바꾸는 테스트.
@Suite struct RunnerAnswerTests {
    static let answers = fixturesRoot.appending(path: "answers")

    static func basicInput() throws -> BriefingInput {
        try BriefingInput.decode(from: Data(contentsOf: fixturesRoot.appending(path: "eval/basic.json")))
    }

    static func answer(_ name: String) throws -> Data {
        try Data(contentsOf: answers.appending(path: name))
    }

    @Test func keepsKnownReferencesAndDropsTheRest() throws {
        let input = try Self.basicInput()
        let decoded = try Answer.decode(Self.answer("realtime-basic.json")).get()
        let checked = decoded.briefing(for: input, runner: .claude, createdAt: at("2026-12-02T15:25:00+09:00"))
        let briefing = checked.briefing

        // 입력에 없는 task:777, 입력에 없던 메일, 형식이 틀린 참조는 버리고 센다.
        #expect(checked.droppedRefs == ["task:777", "mail:10:31", "nonsense"])
        // 참조가 하나도 남지 않은 마지막 할 일은 통째로 빠진다.
        #expect(briefing.todos.count == 6)
        #expect(briefing.todos[0].refs == [.comment(postID: "9003", commentID: "9503"), .task(postID: "9003")])
        #expect(briefing.todos[1].refs == [.chat(roomID: "502", messageID: "7103")])
        #expect(briefing.todos[5].refs == [.slack(channelID: "CEXAMPLE", ts: "1796196000.000100")])
        #expect(briefing.kind == .realtime)
        #expect(briefing.runner == .claude)
    }

    @Test func takesReceiveTimesFromTheInputNotTheAnswer() throws {
        let input = try Self.basicInput()
        let briefing = try Answer.decode(Self.answer("realtime-basic.json")).get()
            .briefing(for: input, runner: .claude, createdAt: input.now).briefing
        // 댓글(15:05)과 업무(15:05) 중 이른 시각, 메시지 시각, Slack ts의 시각.
        #expect(briefing.todos[0].receivedAt == at("2026-12-02T15:05:00+09:00"))
        #expect(briefing.todos[1].receivedAt == at("2026-12-02T14:10:00+09:00"))
        #expect(briefing.todos[5].receivedAt == Date(timeIntervalSince1970: 1_796_196_000.0001))
    }

    @Test func trimsDueAndKeepsItOnlyWhenWritten() throws {
        let input = try Self.basicInput()
        let todos = try Answer.decode(Self.answer("realtime-basic.json")).get()
            .briefing(for: input, runner: .claude, createdAt: input.now).briefing.todos
        #expect(todos[0].due == "다음 주 초")
        #expect(todos[2].due == "12/4(금)")
        #expect(todos[4].due == "12/5(토)")
        #expect(todos[4].nextAction.hasPrefix("해당하면"))
    }

    @Test func readsDueAtInTheInputTimeZoneAndDropsOtherFormats() throws {
        let input = try Self.basicInput()
        let checked = try Answer.decode(Self.answer("realtime-basic.json")).get()
            .briefing(for: input, runner: .claude, createdAt: input.now)
        let todos = checked.briefing.todos
        // 날짜가 정해지지 않은 기한은 글로만 남는다.
        #expect(todos[0].dueAt == nil)
        // 날짜만 있으면 그다음 날 0시부터 기한 지남이다.
        #expect(todos[2].dueAt == at("2026-12-05T00:00:00+09:00"))
        #expect(todos[3].dueAt == at("2026-12-04T00:00:00+09:00"))
        // 시각이 있으면 입력의 시간대(Asia/Seoul)로 읽는다.
        #expect(todos[5].dueAt == at("2026-12-02T17:00:00+09:00"))
        // `YYYY-MM-DD HH:MM`처럼 정해진 형식이 아니면 버리고 세며, 할 일과 적힌 기한은 남긴다.
        #expect(todos[1].dueAt == nil)
        #expect(todos[1].due == "12/4(금) 퇴근 전")
        #expect(checked.droppedDueAts == ["2026-12-04 18:00"])
    }

    @Test func dueAtParsesOnlyTheTwoAgreedFormats() {
        #expect(Answer.deadline("2026-12-31", in: seoul) == at("2027-01-01T00:00:00+09:00"))
        #expect(Answer.deadline("2026-12-07T15:00", in: seoul) == at("2026-12-07T15:00:00+09:00"))
        for bad in ["2026-12-07T15:00:00+09:00", "2026-12-07T15:00:00", "2026-12-07 15:00", "2026-12-07T", "2026-02-30",
                    "2026-12-07T24:00", "12/7(월)", "내일 오전", ""] {
            #expect(Answer.deadline(bad, in: seoul) == nil, "\(bad)")
        }
    }

    @Test func dropsDueAtWithoutAWrittenDue() throws {
        let input = try Self.basicInput()
        let json = #"""
        {"todos": [{"refs": ["task:9001"], "title": "t", "nextAction": "a", "due": null, "dueAt": "2026-12-04", "place": "p"}],
         "handled": [], "digests": [], "coverage": {"slack": {"status": "notRequested", "messages": 0, "reason": null}, "notes": []}}
        """#
        let checked = try Answer.decode(Data(json.utf8)).get().briefing(for: input, runner: .codex, createdAt: input.now)
        #expect(checked.briefing.todos[0].dueAt == nil)
        #expect(checked.droppedDueAts == ["2026-12-04"])
    }

    @Test func digestsKeepKnownReferencesAndAnswersWithoutThemStillDecode() throws {
        let input = try Self.basicInput()
        let json = #"""
        {"todos": [], "handled": [],
         "digests": [{"source": "chat", "place": "방", "text": "요약", "refs": ["chat:502:7103", "task:777"]},
                     {"source": "slack", "place": "#dev", "text": "요약", "refs": ["slack:CEXAMPLE:1796196000.000100"]},
                     {"source": "mail", "place": "운영팀", "text": "요약"}],
         "coverage": {"slack": {"status": "notRequested", "messages": 0, "reason": null}, "notes": []}}
        """#
        let checked = try Answer.decode(Data(json.utf8)).get().briefing(for: input, runner: .claude, createdAt: input.now)
        // 입력에 없는 참조는 할 일처럼 버리고 센다. refs가 없는 요약은 근거 없이 남는다.
        #expect(checked.briefing.digests.map(\.refs) == [
            [.chat(roomID: "502", messageID: "7103")],
            [.slack(channelID: "CEXAMPLE", ts: "1796196000.000100")],
            [],
        ])
        #expect(checked.droppedRefs == ["task:777"])
    }

    @Test func countsDoorayCoverageFromTheInputAndSlackFromTheAnswer() throws {
        let input = try Self.basicInput()
        let decoded = try Answer.decode(Self.answer("realtime-basic.json")).get()

        // 입력이 Slack을 요구하지 않았으면 답의 Slack 결과는 쓰지 않는다.
        let withoutSlack = decoded.briefing(for: input, runner: .claude, createdAt: input.now).briefing.coverage
        #expect(withoutSlack.checked == [.chat: 8, .task: 6])
        #expect(withoutSlack.unavailable.isEmpty)
        #expect(withoutSlack.partial == ["#random 채널은 첫 페이지만 확인"])

        let slackInput = input.with(slack: SlackCheckpoint(checkedAt: nil, reported: []))
        let withSlack = decoded.briefing(for: slackInput, runner: .claude, createdAt: input.now).briefing.coverage
        #expect(withSlack.checked == [.chat: 8, .task: 6, .slack: 12])
    }

    @Test func reportsSlackAsUnavailableWhenTheRunnerCouldNotReadIt() throws {
        let input = try Self.basicInput().with(slack: SlackCheckpoint(checkedAt: nil, reported: []))
        let briefing = try Answer.decode(Self.answer("realtime-no-slack.json")).get()
            .briefing(for: input, runner: .codex, createdAt: input.now).briefing
        #expect(briefing.todos.isEmpty)
        #expect(briefing.coverage.unavailable == [.slack: "Slack 도구 없음"])
    }

    @Test func describesSchemaViolationsWithoutValues() throws {
        #expect(Answer.decode(try Self.answer("missing-next-action.json")) == .failure(.invalidAnswer("answer.todos[0].nextAction is missing")))
        #expect(Answer.decode(Data(#"{"todos":"비밀 본문","handled":[],"digests":[],"coverage":{"slack":{"status":"read","messages":0,"reason":null},"notes":[]}}"#.utf8))
            == .failure(.invalidAnswer("answer.todos has the wrong type")))
        #expect(Answer.decode(Data("그냥 글".utf8)) == .failure(.invalidAnswer("not JSON")))
        let unknownStatus = #"{"todos":[],"handled":[],"digests":[],"coverage":{"slack":{"status":"maybe","messages":0,"reason":null},"notes":[]}}"#
        #expect(Answer.decode(Data(unknownStatus.utf8)) == .failure(.invalidAnswer("answer.coverage.slack.status has an unknown value")))
    }

    @Test func readsClaudeResultObjectsAndVerboseArrays() throws {
        let object = Data(#"{"type":"result","total_cost_usd":0.5,"structured_output":{"a":1}}"#.utf8)
        let found = Runner.structuredOutput(in: object)
        #expect(String(decoding: found.data, as: UTF8.self) == #"{"a":1}"#)
        #expect(found.cost == 0.5)

        let array = Data(#"[{"type":"system"},{"type":"result","structured_output":{"b":2}}]"#.utf8)
        #expect(String(decoding: Runner.structuredOutput(in: array).data, as: UTF8.self) == #"{"b":2}"#)

        let empty = Data(#"{"type":"result","result":"","structured_output":null}"#.utf8)
        #expect(Runner.structuredOutput(in: empty).data.isEmpty)

        let stream = Data("""
        {"type":"system","subtype":"init"}
        {"type":"assistant","message":{"content":[{"type":"tool_use","name":"StructuredOutput","input":{}}]}}
        {"type":"result","total_cost_usd":0.25,"structured_output":{"c":3}}

        """.utf8)
        let streamed = Runner.structuredOutput(in: stream)
        #expect(String(decoding: streamed.data, as: UTF8.self) == #"{"c":3}"#)
        #expect(streamed.cost == 0.25)
    }
}

/// 입력 JSON과 번들 리소스 테스트.
@Suite struct BriefingInputTests {
    @Test func evalFixtureRoundTripsWithoutLoss() throws {
        let input = try RunnerAnswerTests.basicInput()
        let again = try BriefingInput.decode(from: input.json())
        #expect(again == input)
        #expect(input.messenger?.messages.count == 8)
        #expect(input.tasks?.tasks.map(\.key) == ["예시-앱-개편-35", "예시-앱-개편-44", "예시-앱-개편-38", "예시-앱-개편-41"])
        #expect(input.messenger?.messages[1].sender == .member(name: "홍길동", isMe: true))
        #expect(input.messenger?.messages[3].sender == .bot)
    }

    @Test func reportedMarksRoundTripOnEveryKindOfItem() throws {
        let full = try BriefingInput.decode(from: Data(contentsOf: fixturesRoot.appending(path: "eval/full.json")))
        #expect(full.kind == .full)
        #expect(full.reported == [.chat(roomID: "501", messageID: "7001")])
        #expect(try BriefingInput.decode(from: full.json()) == full)

        // 메시지·업무·댓글·관계없는 새 업무 모두에 표시가 붙고, 입력에 없는 항목의 표시는 버린다.
        let base = try RunnerAnswerTests.basicInput()
        let marked: Set<ItemRef> = [
            .chat(roomID: "502", messageID: "7103"), .task(postID: "9001"), .comment(postID: "9003", commentID: "9503"),
            .task(postID: "9005"), .task(postID: "404"), .slack(channelID: "C1", ts: "1.2"),
        ]
        let input = BriefingInput(
            kind: .full, now: base.now, timeZone: base.timeZone, context: base.context,
            messenger: base.messenger, tasks: base.tasks, slack: nil, reported: marked
        )
        #expect(input.reported.count == 4)
        let text = String(decoding: try input.json(), as: UTF8.self)
        #expect(text.components(separatedBy: #""reported":true"#).count == 5)
        #expect(try BriefingInput.decode(from: input.json()) == input)
        // 실시간 브리핑처럼 표시가 없으면 JSON에 키가 없다.
        #expect(!String(decoding: try base.json(), as: UTF8.self).contains("reported"))
    }

    @Test func writesReferencesAndLocalTimesForTheAI() throws {
        let text = String(decoding: try RunnerAnswerTests.basicInput().json(), as: UTF8.self)
        #expect(text.contains(#""ref":"comment:9003:9503""#))
        #expect(text.contains(#""ref":"chat:502:7103""#))
        #expect(text.contains(#""at":"2026-12-02T14:10:00+09:00""#))
        #expect(text.contains(#""slack":null"#))
        #expect(text.contains(#""roles":["assignee","author"]"#))
    }

    @Test func knowsEveryDoorayItemItHolds() throws {
        let known = try RunnerAnswerTests.basicInput().knownItems
        // 메시지 8 + 업무 4 + 댓글 2 + 관계없는 새 업무 1
        #expect(known.count == 15)
        #expect(known[.task(postID: "9005")] == at("2026-12-02T09:50:00+09:00"))
    }

    @Test func slackCheckpointKeepsOnlySlackReferences() {
        let checkpoint = SlackCheckpoint(checkedAt: nil, reported: [.task(postID: "1"), .slack(channelID: "C1", ts: "1.2")])
        #expect(checkpoint.reported == [.slack(channelID: "C1", ts: "1.2")])
    }

    @Test func bundlesTheRealtimeInstructionsAndTheSchema() throws {
        let instructions = try #require(Prompt.instructions(for: .realtime))
        #expect(instructions.contains("# 공통 규칙"))
        #expect(instructions.contains("# 실시간 브리핑"))
        let full = try #require(Prompt.instructions(for: .full))
        #expect(full.contains("# 공통 규칙"))
        #expect(full.contains("# 오늘 전체 브리핑"))
        let schema = try JSONSerialization.jsonObject(with: Data(contentsOf: #require(Prompt.schemaFile))) as? [String: Any]
        #expect((schema?["required"] as? [String]) == ["todos", "handled", "digests", "coverage", "memory"])
        let todo = ((schema?["properties"] as? [String: Any])?["todos"] as? [String: Any])?["items"] as? [String: Any]
        #expect((todo?["required"] as? [String])?.contains("dueAt") == true)
        let digest = ((schema?["properties"] as? [String: Any])?["digests"] as? [String: Any])?["items"] as? [String: Any]
        #expect((digest?["required"] as? [String]) == ["source", "place", "text", "refs"])
    }
}

extension BriefingInput {
    func with(slack: SlackCheckpoint?) -> BriefingInput {
        BriefingInput(kind: kind, now: now, timeZone: timeZone, context: context, messenger: messenger, tasks: tasks, slack: slack, reported: reported)
    }
}
