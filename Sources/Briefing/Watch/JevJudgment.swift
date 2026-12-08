// Author: JunyoungJung · 2026-12-08
import DooraySync
import Foundation

/// Jev 판정의 기준과 질문 배정. 판정기가 돌려준 확률을 트리거로 바꾸는 순수 로직이다.
///
/// | 확률                     | 판정        |
/// |--------------------------|-------------|
/// | 질문 하나라도 0.7 이상   | 트리거      |
/// | 모든 질문이 0.3 미만     | 트리거 아님 |
/// | 그 사이                  | 트리거      |
///
/// 애매하면 트리거한다. 놓치는 것이 한 번 더 실행하는 것보다 비싸기 때문이다.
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

    /// 메신저 메시지 하나를 어떻게 판정할지.
    public enum Route: Equatable, Sendable {
        /// 묻지 않고 트리거하지도 않는다. 내가 보낸 메시지.
        case skip
        /// Jev 판정을 켜도 트리거 규칙으로 정한다.
        case triggerRules
        /// Jev에 묻는다.
        case ask(JevRequest)
    }

    /// 메신저 메시지의 판정 경로.
    ///
    /// 봇 메시지는 장애 질문(outage)으로만 판정해야 한다. 봇이 나에게 일을 부탁하지는 않기 때문이다.
    /// 그 질문이 생기기 전까지는 트리거 규칙(긴급 낱말)으로 정해, 지금 잡히는 봇 장애 알림을 놓치지
    /// 않는다.
    public static func route(for message: ChatMessage, myName: String) -> Route {
        let sender: String
        switch message.sender {
        case .member(_, isMe: true):
            return .skip
        case .bot:
            return .triggerRules
        case .member(let name, isMe: false):
            sender = name.isEmpty ? "이름을 알 수 없는 사람" : name
        }
        let roomKind: JevState.RoomKind = switch message.roomKind {
        case .direct: .direct
        case .group: .group
        case .other: .other
        }
        return .ask(JevRequest(
            ref: .chat(roomID: message.roomID, messageID: message.id),
            questions: [.asksMe],
            state: .chat(me: myName, roomKind: roomKind, room: message.roomTitle, sender: sender, text: message.text)
        ))
    }
}
