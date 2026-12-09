import AppKit
import Briefing
import DooraySync
import Observation
import SwiftUI

/// 패널 머리 아래의 탭.
enum PanelTab: String, Equatable {
    case tasks
    case briefing
}

/// 패널이 고른 탭. 패널을 닫아도 유지해서, 다시 열면 마지막에 보던 탭으로 연다. 브리핑이 꺼져 있으면
/// 탭을 숨기고 업무만 보인다.
@MainActor
@Observable
final class PanelTabSelection {
    var selected: PanelTab = .tasks

    func shown(briefingEnabled: Bool) -> PanelTab {
        briefingEnabled ? selected : .tasks
    }
}

enum PanelAction: Equatable {
    case openTask(DoorayTask)
    /// 업무 줄의 우클릭 메뉴. 고른 기간 동안 그 업무를 숨긴다.
    case hide(DoorayTask, TaskDisplay.HideOption)
    /// "직접 숨긴 업무 n건" 줄. 설정 창의 숨긴 목록을 연다.
    case openHiddenTasks
    /// 우클릭 메뉴의 "완료로 바꾸기…". 패널 안에 확인 카드를 연다.
    case beginEdit(TaskEdit)
    /// 우클릭 메뉴의 "날짜 고르기…". 달력 알럿을 띄운다.
    case pickDue(DoorayTask)
    /// 마감을 바꾼다. nil이면 마감을 없앤다.
    case changeDue(DoorayTask, Date?)
    /// 완료 카드의 "완료로 바꾸기". 댓글이 비어 있으면 남기지 않는다.
    case complete(DoorayTask, comment: String)
    case undoDueChange
    /// 고치기 카드의 취소·닫기.
    case dismissEdit
    /// "오늘" 제목 옆의 정렬 메뉴.
    case setSort(TaskSort)
    case openDooray
    case openSettings
    /// 브리핑 탭으로 바꾼다. 읽지 않은 브리핑이 있으면 그 브리핑으로 스크롤한다.
    case openBriefing
    /// 업무 탭으로 바꾼다.
    case showTasks
    case refresh
    case update
    case quit
}

/// The glass panel under the status item: a borderless, non-activating NSPanel hosting
/// `PanelView`. Opening it never activates ToDooray, so the frontmost app keeps its focus.
@MainActor
final class PanelController {
    private let model: AppModel
    private let briefing: BriefingTab
    private let tabs = PanelTabSelection()
    /// Asked on every placement and never cached: the status item moves and can get hidden.
    private let anchorWindow: () -> NSWindow?
    private let perform: (PanelAction) -> Void
    private var panel: KeyablePanel?
    private var host: SizeReportingHostingView<PanelView>?
    private var eventMonitors: [Any] = []
    private var observations: [(center: NotificationCenter, token: any NSObjectProtocol)] = []

    var onVisibilityChange: ((Bool) -> Void)?

    init(model: AppModel, briefing: BriefingTab, anchorWindow: @escaping () -> NSWindow?, perform: @escaping (PanelAction) -> Void) {
        self.model = model
        self.briefing = briefing
        self.anchorWindow = anchorWindow
        self.perform = perform
    }

    var isOpen: Bool { panel?.isVisible == true }
    var windowNumber: Int? { isOpen ? panel?.windowNumber : nil }
    /// 화면에 떠 있는 동안의 패널 창.
    var visibleWindow: NSWindow? { isOpen ? panel : nil }
    /// The visible glass, without the transparent shadow margin around it.
    var frame: NSRect? {
        guard isOpen, let panel else { return nil }
        return panel.frame.insetBy(dx: PanelView.shadowMargin, dy: PanelView.shadowMargin)
    }

    /// 지금 보이는 탭. 브리핑이 꺼져 있으면 늘 업무 탭이다.
    var shownTab: PanelTab { tabs.shown(briefingEnabled: model.briefing.enabled) }

    func toggle() {
        if isOpen { close() } else { open() }
    }

    /// 메뉴바 항목이나 앱 다시 열기로 연다. 마지막에 보던 탭으로 열린다.
    func open() {
        guard !isOpen else { return }
        let panel = self.panel ?? makePanel()
        self.panel = panel
        place()
        panel.orderFrontRegardless()
        // Key without activating the app, so Escape reaches the panel.
        panel.makeKey()
        installDismissal()
        onVisibilityChange?(true)
        if tabs.selected == .briefing { briefing.entered() }
        // 지난번에 열었을 때의 고치기 카드는 치운다. 보내는 중인 카드는 결과가 나올 때까지 둔다.
        model.dismissEdit()
        model.refresh(.panelOpened)
    }

    func close() {
        guard isOpen else { return }
        // 날짜 고르기 알럿은 패널에서 시작한 흐름이므로 함께 닫는다.
        DueDateAlert.cancel()
        panel?.orderOut(nil)
        removeDismissal()
        // 탭은 그대로 두어 다시 열면 같은 화면을 보인다. 브리핑 탭이었으면 지금 보이는 것을 본 것으로 친다.
        if tabs.selected == .briefing { briefing.left() }
        onVisibilityChange?(false)
    }

    /// 브리핑 탭을 보인다. 패널이 닫혀 있으면 연다. `day`(nil이면 오늘)를 읽고, `focus`를 주면 그
    /// 브리핑으로 스크롤한다. 알림, 아래 줄의 브리핑 단추, 미확인 브리핑 수가 부른다.
    func showBriefing(day: LocalDay? = nil, focus: UUID? = nil) async {
        await briefing.load(day: day, focus: focus)
        select(.briefing)
        open()
    }

    /// 탭을 바꾼다. 패널이 열려 있으면 브리핑 탭에 들어갈 때 읽지 않은 표시를 지우고, 떠날 때 그때를
    /// 본 시각으로 둔다. 닫혀 있으면 탭만 바꾸고, 그 처리는 `open()`·`close()`가 한다.
    func select(_ tab: PanelTab) {
        guard tab != tabs.selected else { return }
        if isOpen, tabs.selected == .briefing { briefing.left() }
        tabs.selected = tab
        if isOpen, tab == .briefing { briefing.entered() }
    }

    private func makePanel() -> KeyablePanel {
        let panel = KeyablePanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.animationBehavior = .utilityWindow
        panel.onEscape = { [weak self] in self?.close() }

        let host = SizeReportingHostingView(rootView: PanelView(model: model, tabs: tabs, briefing: briefing, perform: perform))
        host.sizingOptions = [.intrinsicContentSize]
        host.onSizeChange = { [weak self] in
            guard let self, self.isOpen else { return }
            self.place()
        }
        panel.contentView = host
        self.host = host
        return panel
    }

    private func place() {
        guard let panel, let host else { return }
        let anchor = anchorWindow()
        guard let screen = anchor?.screen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let margin = PanelView.shadowMargin
        let size = host.fittingSize
        let glass = PanelPlacement.frame(
            contentSize: CGSize(width: size.width - 2 * margin, height: size.height - 2 * margin),
            anchor: anchor?.frame,
            visibleFrame: screen.visibleFrame
        )
        panel.setFrame(glass.insetBy(dx: -margin, dy: -margin), display: true)
    }

    /// A mouse-down on the status item is left to the item's own action, which toggles the
    /// panel. Closing here as well would let that action reopen the panel at once. Resigning
    /// key is not a trigger for the same reason: it fires for that click too.
    private func installDismissal() {
        let mouseDown: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: mouseDown, handler: { [weak self] _ in
            self?.closeUnlessOnStatusItem()
        }) {
            eventMonitors.append(monitor)
        }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: mouseDown, handler: { [weak self] event in
            // 앱 안에서는 패널 밖을 누르면 닫는다. 메뉴 막대 아이콘은 그 동작에 맡긴다. 패널이 띄운
            // 날짜 고르기 알럿을 누를 때는 닫지 않는다.
            let onAlert = event.window != nil && event.window === DueDateAlert.window
            // 누른 곳은 이벤트 자신의 위치로 잰다. 실제 클릭이면 커서 위치와 같고, 디버그 콘솔의 `click`처럼
            // 커서를 옮기지 않고 보낸 클릭도 바르게 잰다.
            let location = event.window.map { $0.convertPoint(toScreen: event.locationInWindow) } ?? NSEvent.mouseLocation
            if let self, !onAlert, !(self.frame?.contains(location) ?? false) {
                self.closeUnlessOnStatusItem()
            }
            return event
        }) {
            eventMonitors.append(monitor)
        }

        let workspace = NSWorkspace.shared.notificationCenter
        close(on: NSWorkspace.activeSpaceDidChangeNotification, from: workspace)
        close(on: NSWorkspace.didActivateApplicationNotification, from: workspace) { notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            return app?.processIdentifier != ProcessInfo.processInfo.processIdentifier
        }
        close(on: NSApplication.didChangeScreenParametersNotification, from: .default)
    }

    private func close(
        on name: Notification.Name,
        from center: NotificationCenter,
        when shouldClose: @escaping @Sendable (Notification) -> Bool = { _ in true }
    ) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
            guard shouldClose(notification) else { return }
            MainActor.assumeIsolated { self?.close() }
        }
        observations.append((center, token))
    }

    private func closeUnlessOnStatusItem() {
        if let statusItem = anchorWindow(), statusItem.frame.contains(NSEvent.mouseLocation) { return }
        close()
    }

    private func removeDismissal() {
        eventMonitors.forEach(NSEvent.removeMonitor)
        eventMonitors = []
        observations.forEach { $0.center.removeObserver($0.token) }
        observations = []
    }
}

/// A borderless panel refuses key status by default. This one accepts it, and
/// `.nonactivatingPanel` keeps that from activating the app.
final class KeyablePanel: NSPanel {
    private static let escapeKeyCode: UInt16 = 53

    var onEscape: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == Self.escapeKeyCode {
            onEscape?()
        } else {
            super.keyDown(with: event)
        }
    }
}

/// Reports SwiftUI size changes so an open panel can follow its content with its top edge fixed.
final class SizeReportingHostingView<Content: View>: NSHostingView<Content> {
    var onSizeChange: (() -> Void)?

    override func invalidateIntrinsicContentSize() {
        super.invalidateIntrinsicContentSize()
        // Resizing the window inside this layout pass would re-enter it.
        DispatchQueue.main.async { [weak self] in
            self?.onSizeChange?()
        }
    }
}
