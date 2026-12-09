// Author: JunyoungJung · 2026-12-02
import Briefing
import Foundation

/// 대화 화면의 컨트롤이 요청하는 동작.
enum TranscriptAction: Equatable {
    /// 날짜 줄의 화살표나 빈 화면의 단추로 다른 날짜를 본다. 목록은 맨 아래로 간다.
    case showDay(LocalDay)
    /// 맨 위 전날 줄을 그 자리에서 접거나 펼친다.
    case togglePreviousDay
    case toggleFull(UUID)
    case setFilter(TranscriptFilter)
    case mark(UserAction.Kind)
    case openSettings
    /// "지금 브리핑": 오늘 전체 브리핑을 지금 실행한다.
    case briefNow
    /// "지금 확인": 감지한 새 요청을 대기 시간 없이 바로 확인한다.
    case checkNow
    /// 확인 요청 버블의 "저장". 적은 값을 직접 입력으로 저장한다.
    case answerAsk(MemoryTopic, [MemoryField: String])
    /// 확인 요청 버블의 "묻지 않기".
    case muteAsk(MemoryTopic)
    /// 판단 규칙 제안의 문장을 고쳤다.
    case editRule(String)
    /// 판단 규칙 제안의 "규칙으로 저장".
    case saveRule
    /// 판단 규칙 제안의 "이번만".
    case dismissRule
    case openMemory
    /// 카드의 제목이나 "원문"을 눌렀다. 원문 주소를 연다.
    case openSource(URL)
}

/// 패널의 브리핑 탭이 쓰는 피드와 동작. 탭을 고르고 패널을 여는 일은 `PanelController`가 한다.
@MainActor
final class BriefingTab {
    let feed: BriefingFeed
    private let openSettings: () -> Void
    private let briefNow: () -> Void
    private let checkNow: () -> Void
    private let openMemory: () -> Void
    private let openSource: (URL) -> Void

    init(
        feed: BriefingFeed,
        openSettings: @escaping () -> Void,
        briefNow: @escaping () -> Void = {},
        checkNow: @escaping () -> Void = {},
        openMemory: @escaping () -> Void = {},
        openSource: @escaping (URL) -> Void = { _ in }
    ) {
        self.feed = feed
        self.openSettings = openSettings
        self.briefNow = briefNow
        self.checkNow = checkNow
        self.openMemory = openMemory
        self.openSource = openSource
    }

    /// `day`(nil이면 오늘)와 메모리를 읽는다. `focus`를 주면 탭이 그 브리핑으로 스크롤한다.
    func load(day: LocalDay? = nil, focus: UUID? = nil) async {
        await feed.show(day ?? feed.today, focus: focus)
        await feed.memory.reload()
    }

    /// 탭이 보이기 시작할 때 부른다. 메뉴바의 "새 요청" 표시와 미확인 브리핑 수를 지운다.
    func entered() {
        feed.opened()
    }

    /// 다른 탭으로 가거나 패널을 닫을 때 부른다. 지금 보이는 것은 다음에 본 것으로 친다.
    func left() {
        feed.markSeen()
    }

    func perform(_ action: TranscriptAction) {
        switch action {
        case .showDay(let day):
            Task { await feed.show(day) }
        case .togglePreviousDay:
            feed.togglePreviousDay()
        case .toggleFull(let id):
            feed.toggleFull(id)
        case .setFilter(let filter):
            feed.options.filter = filter
        case .mark(let kind):
            Task {
                // 쓰기에 실패하면 카드는 그대로 두고, 다음에 읽을 때 실제 상태를 보여 준다.
                try? await feed.act(kind)
            }
        case .openSettings:
            openSettings()
        case .briefNow:
            briefNow()
        case .checkNow:
            checkNow()
        case .answerAsk(let topic, let values):
            Task { await feed.answer(topic, values) }
        case .muteAsk(let topic):
            Task { await feed.mute(topic) }
        case .editRule(let text):
            feed.editSuggestion(text)
        case .saveRule:
            Task { await feed.saveSuggestion() }
        case .dismissRule:
            feed.dismissSuggestion()
        case .openMemory:
            openMemory()
        case .openSource(let url):
            openSource(url)
        }
    }
}
