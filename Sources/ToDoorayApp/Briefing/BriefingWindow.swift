// Author: JunyoungJung · 2026-12-02
import AppKit
import Briefing
import SwiftUI

/// 대화 화면의 컨트롤이 요청하는 동작.
enum TranscriptAction: Equatable {
    case showDay(LocalDay)
    case toggleFull(UUID)
    case setFilter(TranscriptFilter)
    case mark(UserAction.Kind)
    case openSettings
    /// "지금 브리핑": 오늘 전체 브리핑을 지금 실행한다.
    case briefNow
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
}

/// 브리핑 창. `TranscriptView`를 담은 크기 조절 가능한 AppKit 창이며, 설정 창과 같은 방식으로 연다.
@MainActor
final class BriefingWindowController: NSObject, NSWindowDelegate {
    let feed: BriefingFeed
    private let openSettings: () -> Void
    private let briefNow: () -> Void
    private let openMemory: () -> Void
    private var window: NSWindow?

    static let defaultSize = NSSize(width: 560, height: 760)
    static let minimumSize = NSSize(width: 380, height: 420)

    init(feed: BriefingFeed, openSettings: @escaping () -> Void, briefNow: @escaping () -> Void = {}, openMemory: @escaping () -> Void = {}) {
        self.feed = feed
        self.openSettings = openSettings
        self.briefNow = briefNow
        self.openMemory = openMemory
    }

    var visibleWindow: NSWindow? { window?.isVisible == true ? window : nil }

    /// `day`(nil이면 오늘)를 읽은 뒤 그 날짜로 창을 연다. `focus`를 주면 그 브리핑으로 스크롤한다.
    /// 창을 열면 메뉴바의 "새 요청" 표시가 사라진다.
    func show(day: LocalDay? = nil, focus: UUID? = nil) async {
        await feed.show(day ?? feed.today, focus: focus)
        await feed.memory.reload()
        let window = self.window ?? makeWindow()
        self.window = window
        // 액세서리 앱의 창은 앱이 활성화된 뒤에야 앞으로 나온다.
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        // 와이어프레임처럼 창을 열 때 입력 칸에 포커스를 두지 않는다. AppKit은 처음 키 창이 될 때 첫 입력 칸을
        // 고르므로, 열자마자 글자가 선택된 칸에 잘못 입력하지 않게 포커스를 비운다. Tab으로는 그대로 옮겨 간다.
        window.makeFirstResponder(nil)
        feed.opened()
    }

    func perform(_ action: TranscriptAction) {
        switch action {
        case .showDay(let day):
            Task { await feed.show(day) }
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
        }
    }

    func windowWillClose(_ notification: Notification) {
        feed.markSeen()
    }

    private func makeWindow() -> NSWindow {
        let view = TranscriptView(feed: feed) { [weak self] in self?.perform($0) }
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.defaultSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        let content = NSHostingController(rootView: view)
        // 크기는 창이 정하고, 대화 내용은 그 안에서 스크롤한다.
        content.sizingOptions = []
        window.contentViewController = content
        window.title = BriefingCopy.windowTitle
        window.isReleasedWhenClosed = false
        window.contentMinSize = Self.minimumSize
        let available = NSScreen.main.map { window.contentRect(forFrameRect: $0.visibleFrame).size } ?? Self.defaultSize
        window.setContentSize(NSSize(
            width: min(Self.defaultSize.width, available.width),
            height: min(Self.defaultSize.height, available.height)
        ))
        window.delegate = self
        window.center()
        return window
    }
}
