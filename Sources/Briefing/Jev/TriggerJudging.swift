// Author: JunyoungJung · 2026-12-08
import Foundation

// Jev 판정의 경계. 감시기는 판정기에 항목과 질문을 넘기고, 질문별 확률이나 실패를 받는다. 확률을
// 트리거로 바꾸는 기준은 판정기 밖의 `JevJudgment`에 있다.

/// Jev에 묻는 질문. 문구는 `JevQuestions`에 모아 둔다.
public enum JevQuestion: String, CaseIterable, Sendable {
    /// 보낸 사람이 나에게 업무상 무언가를 해 달라고 하는가.
    case asksMe = "asks_me"
    /// 방 구성원 모두에게 업무 지시나 기한을 주는가.
    case team
    /// 지금 일어나고 있는 서비스 장애를 알리는가.
    case outage
}

/// 판정할 항목의 상태. 앱이 실제로 가진 값만 넘긴다.
public enum JevState: Equatable, Sendable {
    /// 메신저 메시지. `room`은 1:1 방이면 비어 있을 수 있다.
    case chat(me: String, roomKind: RoomKind, room: String, sender: String, text: String)

    public enum RoomKind: String, Sendable {
        case direct, group, other
    }
}

/// 항목 하나에 대한 판정 요청.
public struct JevRequest: Equatable, Sendable {
    public let ref: ItemRef
    public let questions: [JevQuestion]
    public let state: JevState

    public init(ref: ItemRef, questions: [JevQuestion], state: JevState) {
        self.ref = ref
        self.questions = questions
        self.state = state
    }
}

/// 질문별로 "그렇다"일 확률. 0...1.
public typealias JevAnswers = [JevQuestion: Double]

/// 항목 하나의 Jev 호출이 답을 내지 못한 이유. 실패한 항목은 트리거 규칙으로 판정한다.
public enum JevFailure: Error, Equatable, Sendable {
    /// 키체인에 API 키가 없다.
    case missingKey
    /// 401·403. 키가 틀렸거나 막혔다.
    case keyRejected(status: Int)
    /// 429.
    case rateLimited
    /// 400·422. 모델 ID나 요청 형식이 틀렸다.
    case badRequest(status: Int)
    /// 5xx.
    case serverError(status: Int)
    /// 그 밖의 상태 코드.
    case unexpectedStatus(Int)
    /// 시간 제한을 넘겼다.
    case timedOut
    /// 응답을 받지 못했다.
    case network
    /// 응답을 해석하지 못했다.
    case unreadable
}

/// 감시기가 Jev 판정을 맡기는 길. `JevClient`가 따른다.
public protocol TriggerJudging: Sendable {
    /// 요청마다 결과 하나를 `ref`로 돌려준다.
    func judge(_ requests: [JevRequest]) async -> [ItemRef: Result<JevAnswers, JevFailure>]
}
