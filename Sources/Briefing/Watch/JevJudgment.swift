// Author: JunyoungJung · 2026-12-08
import DooraySync
import Foundation

/// Jev 판정의 기준과 질문 배정. 판정기가 돌려준 확률을 트리거로 바꾸는 순수 로직이다.
/// 표 기반 테스트는 `fixtures/rules/jev-judgment.json`을 읽는다.
///
/// | 확률                     | 판정        |
/// |--------------------------|-------------|
/// | 질문 하나라도 0.7 이상   | 트리거      |
/// | 모든 질문이 0.3 미만     | 트리거 아님 |
/// | 그 사이                  | 트리거      |
/// | outage 0.7 이상          | 바로 실행   |
///
/// 애매하면 트리거한다. 놓치는 것이 한 번 더 실행하는 것보다 비싸기 때문이다.
///
/// | 보낸 곳             | 물을 질문                |
/// |---------------------|--------------------------|
/// | 내가 보낸 메시지    | 묻지 않고 트리거 아님    |
/// | 봇                  | outage                   |
/// | 1:1 방              | asks_me, outage          |
/// | 그룹 방·모르는 방   | asks_me, team, outage    |
public enum JevJudgment {
    /// 이 확률 이상이면 "그렇다"로 본다.
    public static let yes = 0.7
    /// 이 확률 미만이면 "아니다"로 본다.
    public static let no = 0.3

    public static func isTrigger(_ answers: JevAnswers) -> Bool {
        if answers.values.contains(where: { $0 >= yes }) { return true }
        if answers.values.allSatisfy({ $0 < no }) { return false }
        return true
    }

    /// 지금 장애를 알린다. 대기 시간을 건너뛰고 바로 실행한다.
    public static func runsNow(_ answers: JevAnswers) -> Bool {
        (answers[.outage] ?? 0) >= yes
    }

    /// 메신저 메시지 하나를 어떻게 판정할지.
    public enum Route: Equatable, Sendable {
        /// 묻지 않고 트리거하지도 않는다. 내가 보낸 메시지.
        case skip
        /// Jev에 묻는다.
        case ask(JevRequest)
    }

    /// 메신저 메시지의 판정 경로. 봇은 나에게 일을 부탁하지 않으므로 장애만 묻는다. 그룹 방에는 방
    /// 전체에 내린 지시가 있을 수 있어 team을 더 묻는다. 종류를 모르는 방은 놓치지 않게 그룹 방처럼 묻는다.
    public static func route(for message: ChatMessage, myName: String) -> Route {
        let sender: String
        let questions: [JevQuestion]
        switch message.sender {
        case .member(_, isMe: true):
            return .skip
        case .bot:
            sender = "봇"
            questions = [.outage]
        case .member(let name, isMe: false):
            sender = name.isEmpty ? "이름을 알 수 없는 사람" : name
            questions = message.roomKind == .direct ? [.asksMe, .outage] : [.asksMe, .team, .outage]
        }
        let roomKind: JevState.RoomKind = switch message.roomKind {
        case .direct: .direct
        case .group: .group
        case .other: .other
        }
        return .ask(JevRequest(
            ref: .chat(roomID: message.roomID, messageID: message.id),
            questions: questions,
            state: .chat(me: myName, roomKind: roomKind, room: message.roomTitle, sender: sender, text: message.text)
        ))
    }
}
