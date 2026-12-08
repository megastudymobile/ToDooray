// Author: JunyoungJung · 2026-12-08
import Foundation

/// Jev 질문의 문구. 질문과 기준 문구는 사람이 가장 자주 읽고 고치는 곳이라 여기 한 곳에 둔다.
///
/// spec #2의 실측(2026-12-08, 가상 사례 24건)에서 쓴 한국어 문구에서 시작했다. 질문은 상태의
/// `me`, `message`, `room`을 이름으로 가리킨다. 상태의 모양은 `JevClient.stateJSON`에 있다.
enum JevQuestions {
    struct Wording {
        /// 질문. "그렇다"가 참이 되도록 묻는다.
        let instructions: String
        /// "그렇다"인 상황.
        let yes: String
        /// "아니다"인 상황.
        let no: String
    }

    static func wording(for question: JevQuestion) -> Wording {
        switch question {
        case .asksMe:
            Wording(
                instructions: "`message`를 보낸 사람이 `me`에게 업무상 무언가를 해 달라고 요청하는가? 예: 질문에 답하기, 검토, 결정, 자료 보내기, 작업하기.",
                yes: "보낸 사람이 나에게 업무 답변이나 행동을 원한다. 1:1 방의 메시지는 나에게 보낸 것이다.",
                no: "감사·인사·반응만 하거나, 소식·계획을 알리거나, 내가 한 일을 칭찬하거나, 점심·사적인 이야기다."
            )
        case .team:
            Wording(
                instructions: "`message`가 `room`의 구성원들에게 업무상 무언가를 하거나 제출하라고 지시하는가? 기한이 있을 수 있다.",
                yes: "방의 모두에게 업무 지시, 기한, 보고 일정이 주어진다.",
                no: "회의 시각을 알리거나, 결과·회의록을 공유하거나, 가볍게 묻는다."
            )
        case .outage:
            Wording(
                instructions: "`message`가 지금 일어나고 있는 서비스 장애를 알리는가?",
                yes: "에러, 크래시 급증, 서비스 중단처럼 지금 무언가가 고장 나 있다.",
                no: "지금 고장 난 것이 없다. 이미 끝난 장애이거나, 지난 장애의 회고이거나, 일반 요청이다."
            )
        }
    }

    /// 상태의 `room.kind`에 쓰는 방 종류 이름. 질문 기준의 "1:1 방"과 같은 말을 쓴다.
    static func roomKindName(_ kind: JevState.RoomKind) -> String {
        switch kind {
        case .direct: "1:1 방"
        case .group: "그룹 방"
        case .other: "기타 방"
        }
    }
}
