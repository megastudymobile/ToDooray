// Author: JunyoungJung · 2026-12-08
import Foundation
import Testing
@testable import Briefing

private let jevFixtures = fixturesRoot.appending(path: "jev")

private func fixture(_ name: String) throws -> Data {
    try Data(contentsOf: jevFixtures.appending(path: name))
}

/// 받은 요청을 기록하고, 요청마다 정해 둔 응답을 돌려주는 전송 계층. 동시에 보낸 요청 수의 최댓값도 센다.
actor FixtureJevTransport: JevTransport {
    struct Sent: Sendable {
        let url: URL
        let headers: [String: String]
        let body: Data
    }

    private(set) var sent: [Sent] = []
    private(set) var maxInFlight = 0
    private var inFlight = 0
    private let respond: @Sendable (Int) async throws -> (status: Int, body: Data)

    /// `respond`는 몇 번째 요청인지(0부터)를 받는다.
    init(respond: @escaping @Sendable (Int) async throws -> (status: Int, body: Data)) {
        self.respond = respond
    }

    func post(_ url: URL, headers: [String: String], body: Data) async throws -> (status: Int, body: Data) {
        let index = sent.count
        sent.append(Sent(url: url, headers: headers, body: body))
        inFlight += 1
        maxInFlight = max(maxInFlight, inFlight)
        defer { inFlight -= 1 }
        return try await respond(index)
    }
}

private let key = JevAPIKey("ts-test-key-123")!

private func chatRequest(_ id: String = "7001", text: String = "PR 리뷰 부탁드려요") -> JevRequest {
    JevRequest(
        ref: .chat(roomID: "201", messageID: id),
        questions: [.asksMe],
        state: .chat(me: "김담당", roomKind: .direct, room: "", sender: "이동료", text: text)
    )
}

private func client(_ transport: FixtureJevTransport, key: JevAPIKey? = key, timeout: Duration = .seconds(10)) -> JevClient {
    JevClient(key: { key }, transport: transport, timeout: timeout)
}

@Suite struct JevClientTests {
    @Test func theRequestCarriesThePinnedModelTheQuestionAndTheState() async throws {
        let answer = try fixture("answer-asks-me.json")
        let transport = FixtureJevTransport { _ in (200, answer) }

        let results = await client(transport).judge([chatRequest()])

        #expect(results == [.chat(roomID: "201", messageID: "7001"): .success([.asksMe: 0.97])])
        let sent = try #require(await transport.sent.first)
        #expect(sent.url.absoluteString == "https://api.typesafe.ai/v1/systemone")
        #expect(sent.headers["Authorization"] == "Bearer ts-test-key-123")
        #expect(sent.headers["Content-Type"] == "application/json")

        let body = try #require(try JSONSerialization.jsonObject(with: sent.body) as? [String: Any])
        #expect(body["model"] as? String == "jev-1.14.0")
        let state = try #require(body["state"] as? [String: Any])
        #expect(state["me"] as? String == "김담당")
        #expect(state["room"] as? [String: String] == ["kind": "1:1 방"])
        #expect(state["message"] as? [String: String] == ["sender": "이동료", "text": "PR 리뷰 부탁드려요"])
        let questions = try #require(body["questions"] as? [String: [String: Any]])
        #expect(Array(questions.keys) == ["asks_me"])
        let asksMe = try #require(questions["asks_me"])
        #expect(asksMe["type"] as? String == "noul")
        #expect((asksMe["instructions"] as? String)?.contains("`me`") == true)
        #expect((asksMe["criteria"] as? [String: String])?.keys.sorted() == ["false", "true"])
    }

    @Test func aGroupRoomSendsItsName() async throws {
        let answer = try fixture("answer-asks-me.json")
        let transport = FixtureJevTransport { _ in (200, answer) }
        let request = JevRequest(
            ref: .chat(roomID: "301", messageID: "7002"), questions: [.asksMe],
            state: .chat(me: "김담당", roomKind: .group, room: "모바일팀", sender: "최팀장", text: "금요일까지 올려 주세요")
        )

        _ = await client(transport).judge([request])

        let sent = try #require(await transport.sent.first)
        let body = try #require(try JSONSerialization.jsonObject(with: sent.body) as? [String: Any])
        #expect((body["state"] as? [String: Any])?["room"] as? [String: String] == ["kind": "그룹 방", "name": "모바일팀"])
    }

    @Test func aGroupMessageAsksThreeQuestionsInOneRequest() async throws {
        let answer = try fixture("answer-group.json")
        let transport = FixtureJevTransport { _ in (200, answer) }
        let request = JevRequest(
            ref: .chat(roomID: "301", messageID: "7003"), questions: [.asksMe, .team, .outage],
            state: .chat(me: "김담당", roomKind: .group, room: "서비스운영", sender: "윤지호", text: "지금 결제 API에서 500 에러가 계속 나고 있습니다.")
        )

        let results = await client(transport).judge([request])

        #expect(results[request.ref] == .success([.asksMe: 0.85, .team: 0.11, .outage: 0.98]))
        #expect(await transport.sent.count == 1)
        let sent = try #require(await transport.sent.first)
        let body = try #require(try JSONSerialization.jsonObject(with: sent.body) as? [String: Any])
        let questions = try #require(body["questions"] as? [String: [String: Any]])
        #expect(questions.keys.sorted() == ["asks_me", "outage", "team"])
        #expect((questions["team"]?["instructions"] as? String)?.contains("`room`") == true)
        #expect((questions["outage"]?["instructions"] as? String)?.contains("`message`") == true)
    }

    @Test(arguments: [
        (400, JevFailure.badRequest(status: 400)),
        (422, .badRequest(status: 422)),
        (401, .keyRejected(status: 401)),
        (403, .keyRejected(status: 403)),
        (429, .rateLimited),
        (500, .serverError(status: 500)),
        (503, .serverError(status: 503)),
        (302, .unexpectedStatus(302)),
    ])
    func eachStatusHasItsOwnFailure(status: Int, failure: JevFailure) async throws {
        let body = try fixture("unknown-model.json")
        let transport = FixtureJevTransport { _ in (status, body) }

        let results = await client(transport).judge([chatRequest()])

        #expect(results[.chat(roomID: "201", messageID: "7001")] == .failure(failure))
    }

    @Test(arguments: ["answer-missing.json", "unknown-model.json"])
    func anAnswerWithoutTheQuestionIsUnreadable(name: String) async throws {
        let body = try fixture(name)
        let transport = FixtureJevTransport { _ in (200, body) }

        let results = await client(transport).judge([chatRequest()])

        #expect(results[.chat(roomID: "201", messageID: "7001")] == .failure(.unreadable))
    }

    @Test func noKeyFailsEveryItemWithoutSending() async throws {
        let transport = FixtureJevTransport { _ in (200, Data()) }

        let results = await client(transport, key: nil).judge([chatRequest("7001"), chatRequest("7002")])

        #expect(results == [
            .chat(roomID: "201", messageID: "7001"): .failure(.missingKey),
            .chat(roomID: "201", messageID: "7002"): .failure(.missingKey),
        ])
        #expect(await transport.sent.isEmpty)
    }

    @Test func noResponseIsANetworkFailure() async throws {
        let transport = FixtureJevTransport { _ in throw URLError(.notConnectedToInternet) }

        let results = await client(transport).judge([chatRequest()])

        #expect(results[.chat(roomID: "201", messageID: "7001")] == .failure(.network))
    }

    @Test func aSlowAnswerTimesOut() async throws {
        let answer = try fixture("answer-asks-me.json")
        let transport = FixtureJevTransport { index in
            if index == 0 { try await Task.sleep(for: .seconds(30)) }
            return (200, answer)
        }
        let started = ContinuousClock.now

        let results = await client(transport, timeout: .milliseconds(100)).judge([chatRequest("7001"), chatRequest("7002")])

        #expect(results[.chat(roomID: "201", messageID: "7001")] == .failure(.timedOut))
        #expect(results[.chat(roomID: "201", messageID: "7002")] == .success([.asksMe: 0.97]))
        #expect(ContinuousClock.now - started < .seconds(5))
    }

    @Test func cancellingTheCallerCancelsTheRequestWithoutWaitingForTheTimeout() async throws {
        let transport = FixtureJevTransport { _ in
            try await Task.sleep(for: .seconds(30))
            return (200, Data())
        }
        let judging = client(transport)
        let started = ContinuousClock.now
        let task = Task { await judging.judge([chatRequest()]) }
        try await Task.sleep(for: .milliseconds(50))

        task.cancel()
        let results = await task.value

        #expect(results[.chat(roomID: "201", messageID: "7001")] == .failure(.network))
        #expect(ContinuousClock.now - started < .seconds(5))
    }

    @Test func atMostFourRequestsAreInFlight() async throws {
        let answer = try fixture("answer-asks-me.json")
        let transport = FixtureJevTransport { _ in
            try await Task.sleep(for: .milliseconds(20))
            return (200, answer)
        }
        let requests = (0..<10).map { chatRequest("70\($0)") }

        let results = await client(transport).judge(requests)

        #expect(results.count == 10)
        #expect(results.values.allSatisfy { $0 == .success([.asksMe: 0.97]) })
        #expect(await transport.maxInFlight == 4)
    }

    @Test func theKeyNeverShowsInDescriptions() {
        #expect(JevClient.model == "jev-1.14.0")
        for text in [String(describing: key), String(reflecting: key), "\(key)"] {
            #expect(!text.contains("ts-test-key-123"))
        }
        // 공백·줄바꿈만 있거나 헤더에 넣을 수 없는 값은 키가 아니다.
        #expect(JevAPIKey("") == nil)
        #expect(JevAPIKey("  ") == nil)
        #expect(JevAPIKey("ts-key\nX-Other: 1") == nil)
        #expect(JevAPIKey("  ts-key  ")?.reveal() == "ts-key")
    }
}
