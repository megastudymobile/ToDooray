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
    /// "지금 브리핑": 대기 시간을 건너뛰고 지금 확인한다.
    case briefNow
}

/// 브리핑 창. `TranscriptView`를 담은 크기 조절 가능한 AppKit 창이며, 설정 창과 같은 방식으로 연다.
@MainActor
final class BriefingWindowController: NSObject, NSWindowDelegate {
    let feed: BriefingFeed
    private let openSettings: () -> Void
    private let briefNow: () -> Void
    private var window: NSWindow?

    static let defaultSize = NSSize(width: 460, height: 720)
    static let minimumSize = NSSize(width: 380, height: 420)

    init(feed: BriefingFeed, openSettings: @escaping () -> Void, briefNow: @escaping () -> Void = {}) {
        self.feed = feed
        self.openSettings = openSettings
        self.briefNow = briefNow
    }

    var visibleWindow: NSWindow? { window?.isVisible == true ? window : nil }

    /// `day`(nil이면 오늘)를 읽은 뒤 그 날짜로 창을 연다. `focus`를 주면 그 브리핑으로 스크롤한다.
    /// 창을 열면 메뉴바의 "새 요청" 표시가 사라진다.
    func show(day: LocalDay? = nil, focus: UUID? = nil) async {
        await feed.show(day ?? feed.today, focus: focus)
        let window = self.window ?? makeWindow()
        self.window = window
        // 액세서리 앱의 창은 앱이 활성화된 뒤에야 앞으로 나온다.
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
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
        window.setContentSize(Self.defaultSize)
        window.delegate = self
        window.center()
        return window
    }
}
