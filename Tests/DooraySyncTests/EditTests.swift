// Author: JunyoungJung · 2026-12-08
import Foundation
import Testing
@testable import DooraySync

/// 차례로 정해 둔 응답을 주고, 받은 요청을 모두 남기는 전송기.
private actor ScriptedTransport: HTTPTransport {
    struct Step {
        let method: String
        let path: String
        let status: Int
        let body: String
    }

    private var steps: [Step]
    private(set) var requests: [HTTPRequest] = []

    init(_ steps: [Step]) {
        self.steps = steps
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        requests.append(request)
        guard !steps.isEmpty else { return HTTPResponse(status: 599, headers: [:], body: Data()) }
        let step = steps.removeFirst()
        guard step.method == request.method, step.path == request.url.path else {
            return HTTPResponse(status: 598, headers: [:], body: Data())
        }
        return HTTPResponse(status: step.status, headers: [:], body: Data(step.body.utf8))
    }

    /// PUT·POST 본문을 JSON 객체로 읽는다.
    nonisolated func sentJSON(at index: Int) async throws -> [String: Any] {
        let body = try #require(await requests[index].body)
        return try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
    }
}

private let seoul = TimeZone(identifier: "Asia/Seoul")!
private let postPath = "/project/v1/projects/3000000000000000001/posts/5000000000000000001"
private let success = #"{"header":{"isSuccessful":true,"resultCode":0,"resultMessage":""},"result":null}"#

private func date(_ text: String) -> Date {
    try! Date.ISO8601FormatStyle().parse(text)
}

/// `dueDate`가 nil이면 마감 필드가 null인 업무.
private func postJSON(dueDate: String?, updatedAt: String = "2026-11-18T01:00:00Z", version: Int = 7) -> String {
    let due = dueDate.map { "\"\($0)\"" } ?? "null"
    return """
    {"header":{"isSuccessful":true,"resultCode":0,"resultMessage":""},"result":{
      "id":"5000000000000000001","subject":"결제 모듈 오류 수정","project":{"id":"3000000000000000001","code":"FE"},
      "number":1203,"priority":"high","updatedAt":"\(updatedAt)","version":\(version),
      "dueDate":\(due),"dueDateFlag":\(dueDate != nil),"startedAt":"2026-11-10T00:00:00+09:00",
      "milestone":{"id":"7000000000000000001","name":"v1.0.0"},"tags":[{"id":"8000000000000000001"}],
      "estimatedDays":2,"body":{"mimeType":"text/x-markdown","content":"본문 그대로"},
      "users":{
        "from":{"type":"member","member":{"organizationMemberId":"1000000000000000002"}},
        "to":[
          {"type":"member","member":{"organizationMemberId":"1000000000000000001","name":"김담당"},"workflow":{"id":"4000000000000000011"}},
          {"type":"group","group":{"projectMemberGroupId":"9000000000000000001","members":[]},"workflow":null}
        ],
        "cc":[{"type":"emailUser","emailUser":{"emailAddress":"cc@example.com","name":"참조"}}]
      }
    }}
    """
}

private func task(due: String?) -> DoorayTask {
    DoorayTask(
        id: "5000000000000000001",
        projectID: "3000000000000000001",
        projectCode: "FE",
        milestone: nil,
        number: 1203,
        subject: "결제 모듈 오류 수정",
        priority: .high,
        dueDate: due.map(date),
        updatedAt: date("2026-11-18T01:00:00Z"),
        state: .registered,
        isDirectlyAssigned: true
    )
}

private func client(_ transport: ScriptedTransport) -> DoorayClient {
    var policy = SyncPolicy()
    policy.timeZone = seoul
    policy.sleep = { _ in }
    return DoorayClient(apiBase: URL(string: "https://api.example.com")!, token: APIToken("test-token")!, transport: transport, policy: policy)
}

@Suite struct ChangeDueDateTests {
    @Test func keepsEveryOtherFieldAndSendsTheNewDue() async throws {
        let transport = ScriptedTransport([
            .init(method: "GET", path: postPath, status: 200, body: postJSON(dueDate: "2026-11-18T09:00:00Z")),
            .init(method: "PUT", path: postPath, status: 200, body: success),
            .init(method: "GET", path: postPath, status: 200, body: postJSON(dueDate: "2026-12-11T09:00:00Z", updatedAt: "2026-12-08T03:00:00Z", version: 8)),
        ])
        let changed = try await client(transport).changeDueDate(of: task(due: "2026-11-18T09:00:00Z"), to: date("2026-12-11T09:00:00Z"))

        #expect(changed.dueDate == date("2026-12-11T09:00:00Z"))
        #expect(changed.updatedAt == date("2026-12-08T03:00:00Z"))
        #expect(changed.subject == "결제 모듈 오류 수정")

        let sent = try await transport.sentJSON(at: 1)
        #expect(await transport.requests[1].headers["Content-Type"] == "application/json")
        #expect(sent["dueDate"] as? String == "2026-12-11T18:00:00+09:00")
        #expect(sent["dueDateFlag"] as? Bool == true)
        #expect(sent["subject"] as? String == "결제 모듈 오류 수정")
        #expect(sent["version"] as? Int == 7)
        #expect(sent["priority"] as? String == "high")
        #expect(sent["milestoneId"] as? String == "7000000000000000001")
        #expect(sent["tagIds"] as? [String] == ["8000000000000000001"])
        #expect(sent["estimatedDays"] as? Int == 2)
        #expect(sent["startedAt"] as? String == "2026-11-10T00:00:00+09:00")
        #expect((sent["body"] as? [String: String]) == ["mimeType": "text/x-markdown", "content": "본문 그대로"])

        let users = try #require(sent["users"] as? [String: [[String: Any]]])
        let to = try #require(users["to"])
        #expect(to.map { $0["type"] as? String } == ["member", "group"])
        // 사람마다 다른 상태는 보내지 않는다.
        #expect(to.allSatisfy { $0["workflow"] == nil })
        // 대상을 가리키는 값만 보낸다. 그룹의 구성원 목록은 다시 보내지 않는다.
        #expect((to[0]["member"] as? [String: String]) == ["organizationMemberId": "1000000000000000001"])
        #expect((to[1]["group"] as? [String: String]) == ["projectMemberGroupId": "9000000000000000001"])
        #expect((users["cc"]?.first?["emailUser"] as? [String: String]) == ["emailAddress": "cc@example.com", "name": "참조"])
    }

    @Test func emptyFieldsAreLeftOutButARemovedDueIsNull() async throws {
        let bare = postJSON(dueDate: "2026-11-18T09:00:00Z")
            .replacingOccurrences(of: #""version":7,"#, with: "")
            .replacingOccurrences(of: #""milestone":{"id":"7000000000000000001","name":"v1.0.0"}"#, with: #""milestone":null"#)
        let transport = ScriptedTransport([
            .init(method: "GET", path: postPath, status: 200, body: bare),
            .init(method: "PUT", path: postPath, status: 200, body: success),
            .init(method: "GET", path: postPath, status: 200, body: postJSON(dueDate: nil)),
        ])
        _ = try await client(transport).changeDueDate(of: task(due: "2026-11-18T09:00:00Z"), to: nil)

        let sent = try await transport.sentJSON(at: 1)
        #expect(!sent.keys.contains("version"))
        #expect(!sent.keys.contains("milestoneId"))
        #expect(sent["dueDate"] is NSNull)
    }

    @Test func aBadRequestSurfacesDoorayReason() async throws {
        let rejected = #"{"header":{"isSuccessful":false,"resultCode":-400,"resultMessage":"dueDate is invalid"},"result":null}"#
        let transport = ScriptedTransport([
            .init(method: "GET", path: postPath, status: 200, body: postJSON(dueDate: nil)),
            .init(method: "PUT", path: postPath, status: 400, body: rejected),
        ])
        await #expect(throws: DoorayError.api(code: -400, message: "dueDate is invalid")) {
            _ = try await client(transport).changeDueDate(of: task(due: nil), to: date("2026-12-11T09:00:00Z"))
        }
    }

    @Test func removingTheDueSendsNullAndTurnsTheFlagOff() async throws {
        let transport = ScriptedTransport([
            .init(method: "GET", path: postPath, status: 200, body: postJSON(dueDate: "2026-11-18T09:00:00Z")),
            .init(method: "PUT", path: postPath, status: 200, body: success),
            .init(method: "GET", path: postPath, status: 200, body: postJSON(dueDate: nil)),
        ])
        let changed = try await client(transport).changeDueDate(of: task(due: "2026-11-18T09:00:00Z"), to: nil)

        #expect(changed.dueDate == nil)
        let sent = try await transport.sentJSON(at: 1)
        #expect(sent.keys.contains("dueDate"))
        #expect(sent["dueDate"] is NSNull)
        #expect(sent["dueDateFlag"] as? Bool == false)
    }

    @Test func aDueSomeoneElseMovedStopsBeforeWriting() async throws {
        let transport = ScriptedTransport([
            .init(method: "GET", path: postPath, status: 200, body: postJSON(dueDate: "2026-11-20T09:00:00Z")),
        ])
        await #expect(throws: DoorayError.conflict) {
            _ = try await client(transport).changeDueDate(of: task(due: "2026-11-18T09:00:00Z"), to: date("2026-12-11T09:00:00Z"))
        }
        #expect(await transport.requests.map(\.method) == ["GET"])
    }

    @Test func aDueThatDidNotChangeIsReported() async throws {
        let transport = ScriptedTransport([
            .init(method: "GET", path: postPath, status: 200, body: postJSON(dueDate: "2026-11-18T09:00:00Z")),
            .init(method: "PUT", path: postPath, status: 200, body: success),
            .init(method: "GET", path: postPath, status: 200, body: postJSON(dueDate: "2026-11-18T09:00:00Z")),
        ])
        await #expect(throws: DoorayError.notApplied) {
            _ = try await client(transport).changeDueDate(of: task(due: "2026-11-18T09:00:00Z"), to: date("2026-12-11T09:00:00Z"))
        }
    }

    @Test func aRefusedWriteSurfacesTheStatus() async throws {
        let transport = ScriptedTransport([
            .init(method: "GET", path: postPath, status: 200, body: postJSON(dueDate: nil)),
            .init(method: "PUT", path: postPath, status: 403, body: ""),
        ])
        await #expect(throws: DoorayError.http(status: 403)) {
            _ = try await client(transport).changeDueDate(of: task(due: nil), to: date("2026-12-11T09:00:00Z"))
        }
    }

    @Test func aWriteTheAPIRejectsSurfacesItsMessage() async throws {
        let rejected = #"{"header":{"isSuccessful":false,"resultCode":-100,"resultMessage":"권한 없음"},"result":null}"#
        let transport = ScriptedTransport([
            .init(method: "GET", path: postPath, status: 200, body: postJSON(dueDate: nil)),
            .init(method: "PUT", path: postPath, status: 200, body: rejected),
        ])
        await #expect(throws: DoorayError.api(code: -100, message: "권한 없음")) {
            _ = try await client(transport).changeDueDate(of: task(due: nil), to: date("2026-12-11T09:00:00Z"))
        }
    }

    @Test func anAssigneeThatCannotBeKeptStopsBeforeWriting() async throws {
        let broken = postJSON(dueDate: nil).replacingOccurrences(
            of: #"{"type":"group","group":{"projectMemberGroupId":"9000000000000000001","members":[]},"workflow":null}"#,
            with: #"{"type":"group","group":null}"#
        )
        let transport = ScriptedTransport([.init(method: "GET", path: postPath, status: 200, body: broken)])
        await #expect(throws: DoorayError.invalidResponse("users")) {
            _ = try await client(transport).changeDueDate(of: task(due: nil), to: date("2026-12-11T09:00:00Z"))
        }
        #expect(await transport.requests.count == 1)
    }
}

@Suite struct MarkDoneTests {
    @Test func doneIsOnePostWithoutABody() async throws {
        let transport = ScriptedTransport([.init(method: "POST", path: postPath + "/set-done", status: 200, body: success)])
        try await client(transport).markDone(task(due: nil))
        let request = try #require(await transport.requests.first)
        #expect(request.method == "POST")
        #expect(request.body == nil)
    }

    @Test func aCommentIsMarkdown() async throws {
        let created = #"{"header":{"isSuccessful":true,"resultCode":0,"resultMessage":""},"result":{"id":"6000000000000000001"}}"#
        let transport = ScriptedTransport([.init(method: "POST", path: postPath + "/logs", status: 200, body: created)])
        try await client(transport).addComment(to: task(due: nil), markdown: "배포로 해결")
        let sent = try await transport.sentJSON(at: 0)
        #expect((sent["body"] as? [String: String]) == ["mimeType": "text/x-markdown", "content": "배포로 해결"])
    }

    @Test func aDoneTheServerRefusesThrows() async throws {
        let transport = ScriptedTransport([.init(method: "POST", path: postPath + "/set-done", status: 404, body: "")])
        await #expect(throws: DoorayError.http(status: 404)) {
            try await client(transport).markDone(task(due: nil))
        }
    }
}
