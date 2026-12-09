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

    // MARK: 소속 추정

    /// 소속 추정 요청의 질문 이름. 모델은 이름을 보지 않는다.
    static let teamChoiceID = "team"
    static let teamEvidenceID = "evidence_shows_team"

    /// 어느 팀인지 고르는 Choice. 상태의 `person`과 `evidence`를 가리킨다.
    static let teamChoice = "`person`은 어느 팀 소속인가? `evidence`는 `person`이 직접 쓴 메시지와 업무 글이다."

    /// Choice의 선택지 설명. 팀 이름은 선택지 이름으로 따로 간다.
    static func teamOption(_ team: TeamCandidate) -> String {
        var parts: [String] = []
        if team.isMine { parts.append("사용자 본인이 속한 팀.") }
        if !team.members.isEmpty { parts.append("이 팀으로 알려진 사람: \(team.members.joined(separator: ", ")).") }
        return parts.isEmpty ? "이 회사의 팀." : parts.joined(separator: " ")
    }

    /// 근거가 후보 팀 가운데 하나를 보여 주는지 묻는 Noul. Choice는 맞는 팀이 없어도 하나를 고르므로
    /// 함께 묻는다(TypeSafe의 companion Noul).
    static func teamEvidence(_ teams: [TeamCandidate]) -> Wording {
        Wording(
            instructions: "`evidence`를 보면 `person`이 다음 팀 가운데 한 팀의 소속인지 알 수 있는가? 팀: \(teams.map(\.name).joined(separator: ", "))",
            yes: "`person`이 그 팀을 '저희 팀'처럼 자기 팀으로 부르거나, 그 팀의 일을 자기 일로 맡아 이야기하거나, 그 팀 사람으로 소개되거나, 그 팀의 방에서 팀원으로 일한다.",
            no: "`person`의 팀이 드러나지 않거나, 목록에 없는 팀의 사람으로 보인다. 그 팀과 함께 일하거나 그 팀에 요청하는 것만으로는 그 팀 소속이 아니다."
        )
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
