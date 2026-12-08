// Author: JunyoungJung · 2026-12-08
import Foundation
import os

/// TypeSafe API 키. 앞뒤 공백을 자르고, 헤더 한 줄에 들어갈 수 있는 값만 받는다. 설명·디버그 출력에는
/// 값이 나오지 않는다.
public struct JevAPIKey: Sendable, Hashable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    private let secret: String

    /// 비었거나 공백·제어 문자·ASCII 밖의 문자가 있으면 nil.
    public init?(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.unicodeScalars.allSatisfy({ $0.isASCII && $0.value > 0x20 && $0.value < 0x7F })
        else { return nil }
        secret = trimmed
    }

    public func reveal() -> String { secret }

    public var description: String { "JevAPIKey(•••)" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: []) }
}

/// Jev 클라이언트가 HTTP를 보내는 길. 테스트가 바꿔 끼운다.
public protocol JevTransport: Sendable {
    /// 응답이 없을 때만 던진다. 2xx가 아닌 상태도 정상 반환이다.
    func post(_ url: URL, headers: [String: String], body: Data) async throws -> (status: Int, body: Data)
}

/// URLSession으로 보내는 전송 계층.
public struct URLSessionJevTransport: JevTransport {
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        // 클라이언트의 시간 제한이 먼저 끝난다. 이 값은 그보다 늦은 안전망이다.
        configuration.timeoutIntervalForRequest = 30
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()

    public init() {}

    public func post(_ url: URL, headers: [String: String], body: Data) async throws -> (status: Int, body: Data) {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (http.statusCode, data)
    }
}

/// TypeSafe System One HTTP API(`POST /v1/systemone`)로 Jev에 묻는 판정기.
///
/// - 모델 ID는 `jev-1.14.0`으로 고정한다. 모델이 바뀌어 기준값이 조용히 어긋나지 않게 하려는 것이다.
/// - 항목마다 요청 하나를 보내고, 동시에 보내는 요청은 4개까지다.
/// - 요청마다 시간 제한을 둔다. 제한을 넘기면 응답을 기다리지 않고 그 항목을 `timedOut`으로 돌려주고,
///   보낸 요청은 취소한다. 취소가 전송 계층에 닿기까지의 시간은 보장하지 않는다.
/// - API 키는 판정할 때마다 키 제공자에게서 받는다. 로그에는 실패 이유와 상태 코드만 남긴다.
public struct JevClient: TriggerJudging {
    public static let model = "jev-1.14.0"
    public static let endpoint = URL(string: "https://api.typesafe.ai/v1/systemone")!
    public static let maxConcurrentRequests = 4
    /// 요청 하나의 시간 제한 시작값. 라이브 평가의 지연 측정으로 조정한다.
    public static let standardTimeout: Duration = .seconds(10)

    private let key: @Sendable () async -> JevAPIKey?
    private let transport: any JevTransport
    private let timeout: Duration
    private static let log = Logger(subsystem: "ToDooray", category: "jev")

    public init(
        key: @escaping @Sendable () async -> JevAPIKey?,
        transport: any JevTransport = URLSessionJevTransport(),
        timeout: Duration = JevClient.standardTimeout
    ) {
        self.key = key
        self.transport = transport
        self.timeout = timeout
    }

    public func judge(_ requests: [JevRequest]) async -> [ItemRef: Result<JevAnswers, JevFailure>] {
        guard !requests.isEmpty else { return [:] }
        guard let key = await key() else {
            return Dictionary(requests.map { ($0.ref, .failure(.missingKey)) }, uniquingKeysWith: { first, _ in first })
        }

        var results: [ItemRef: Result<JevAnswers, JevFailure>] = [:]
        await withTaskGroup(of: (ItemRef, Result<JevAnswers, JevFailure>).self) { group in
            var waiting = requests.makeIterator()
            // 처음 4개를 보내고, 하나가 끝날 때마다 다음 하나를 보낸다.
            for _ in 0..<Self.maxConcurrentRequests {
                guard let request = waiting.next() else { break }
                group.addTask { (request.ref, await ask(request, key: key)) }
            }
            while let (ref, result) = await group.next() {
                results[ref] = result
                if let request = waiting.next() {
                    group.addTask { (request.ref, await ask(request, key: key)) }
                }
            }
        }
        return results
    }

    // MARK: 요청 하나

    private func ask(_ request: JevRequest, key: JevAPIKey) async -> Result<JevAnswers, JevFailure> {
        let body: Data
        do {
            body = try JSONSerialization.data(withJSONObject: Self.requestJSON(request), options: [.sortedKeys])
        } catch {
            return .failure(.unreadable)
        }
        let headers = [
            "Authorization": "Bearer \(key.reveal())",
            "Content-Type": "application/json",
        ]
        let transport = transport
        let response = await Self.withDeadline(timeout) {
            do {
                return .success(try await transport.post(Self.endpoint, headers: headers, body: body))
            } catch {
                return .failure(.network)
            }
        }
        let result = response.flatMap { Self.answers(status: $0.status, body: $0.body, asked: request.questions) }
        if case .failure(let failure) = result {
            Self.log.error("jev request failed: \(String(describing: failure), privacy: .public)")
        }
        return result
    }

    /// `work`의 결과나, `limit`이 먼저 지나면 `timedOut`. 제한이 지나면 `work`를 취소하고 끝나기를
    /// 기다리지 않는다. 부르는 쪽이 취소되면 `work`도 취소한다.
    private static func withDeadline(
        _ limit: Duration,
        _ work: @escaping @Sendable () async -> Result<(status: Int, body: Data), JevFailure>
    ) async -> Result<(status: Int, body: Data), JevFailure> {
        let first = FirstResult<Result<(status: Int, body: Data), JevFailure>>()
        let worker = Task {
            first.offer(await work())
        }
        let timer = Task {
            try? await Task.sleep(for: limit)
            guard !Task.isCancelled else { return }
            worker.cancel()
            first.offer(.failure(.timedOut))
        }
        let result = await withTaskCancellationHandler {
            await first.value()
        } onCancel: {
            worker.cancel()
        }
        timer.cancel()
        return result
    }

    // MARK: 요청과 응답의 모양

    /// 요청 본문. 질문 이름은 `JevQuestion`의 원시값이다.
    static func requestJSON(_ request: JevRequest) -> [String: Any] {
        var questions: [String: Any] = [:]
        for question in request.questions {
            let wording = JevQuestions.wording(for: question)
            questions[question.rawValue] = [
                "type": "noul",
                "instructions": wording.instructions,
                "criteria": ["true": wording.yes, "false": wording.no],
            ]
        }
        return ["model": model, "state": stateJSON(request.state), "questions": questions]
    }

    /// 상태. 질문이 `me`, `room`, `message`로 가리킨다. 비어 있는 방 이름은 넣지 않는다. 빈 값도
    /// 판단의 신호로 읽힐 수 있기 때문이다.
    static func stateJSON(_ state: JevState) -> [String: Any] {
        switch state {
        case .chat(let me, let roomKind, let room, let sender, let text):
            var roomJSON = ["kind": JevQuestions.roomKindName(roomKind)]
            if !room.isEmpty { roomJSON["name"] = room }
            return [
                "me": me,
                "room": roomJSON,
                "message": ["sender": sender, "text": text],
            ]
        }
    }

    /// 상태 코드와 본문을 질문별 확률로. 물은 질문의 답이 하나라도 없거나 0...1 밖이면 해석 실패다.
    static func answers(status: Int, body: Data, asked: [JevQuestion]) -> Result<JevAnswers, JevFailure> {
        switch status {
        case 200..<300: break
        case 400, 422: return .failure(.badRequest(status: status))
        case 401, 403: return .failure(.keyRejected(status: status))
        case 429: return .failure(.rateLimited)
        case 500..<600: return .failure(.serverError(status: status))
        default: return .failure(.unexpectedStatus(status))
        }
        guard let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let answers = json["answers"] as? [String: Any]
        else { return .failure(.unreadable) }

        var probabilities: JevAnswers = [:]
        for question in asked {
            guard let answer = answers[question.rawValue] as? [String: Any],
                  let noul = (answer["noul"] as? NSNumber)?.doubleValue,
                  (0...1).contains(noul)
            else { return .failure(.unreadable) }
            probabilities[question] = noul
        }
        return .success(probabilities)
    }
}

/// 여러 곳이 내놓는 결과 가운데 먼저 온 하나. 늦은 결과는 버린다. 결과가 기다리기 전에 와도 남겨 둔다.
private final class FirstResult<Value: Sendable>: Sendable {
    private struct State {
        var value: Value?
        var waiting: CheckedContinuation<Value, Never>?
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    func offer(_ value: Value) {
        let waiting = state.withLock { state -> CheckedContinuation<Value, Never>? in
            guard state.value == nil else { return nil }
            state.value = value
            defer { state.waiting = nil }
            return state.waiting
        }
        waiting?.resume(returning: value)
    }

    /// 먼저 온 결과. 아직 없으면 올 때까지 기다린다.
    func value() async -> Value {
        await withCheckedContinuation { continuation in
            let ready = state.withLock { state -> Value? in
                if let value = state.value { return value }
                state.waiting = continuation
                return nil
            }
            if let ready { continuation.resume(returning: ready) }
        }
    }
}
