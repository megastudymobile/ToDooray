import AppKit
import Briefing
import DooraySync

/// The app target is one line: `ToDooray.run()`.
public enum ToDooray {
    /// Plain AppKit lifecycle. A SwiftUI `MenuBarExtra` cannot be opened or closed from code.
    @MainActor
    public static func run() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: AppModel?
    private var statusItem: StatusItemController?
    private var panel: PanelController?
    private var settingsWindow: SettingsWindowController?
    private var onboardingWindow: OnboardingWindowController?
    private var memoryWindow: MemoryWindowController?
    #if DEBUG
    private var console: DebugConsole?
    #endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = Self.makeMainMenu()

        let notifier = Notifier.system()
        let store = SettingsStore()
        let model = AppModel(store: store, feed: ReleaseFeed(), notifier: notifier)
        let mail = MailConnection(store: store)
        let jev = JevConnection(store: store, model: model)
        #if DEBUG
        if let frozen = Self.frozenNow() { model.freezeClock(at: frozen) }
        #endif
        let briefingDirectory = Self.briefingDirectory()
        let briefingStore = BriefingStore(directory: briefingDirectory)
        let memoryStore = MemoryStore(directory: briefingDirectory, legacy: Self.legacyMemoryFile())
        let runner = Runner(directory: Self.runnerDirectory())
        // Jev 판정기는 판정할 때마다 키체인에서 키를 읽는다. 키를 지우면 다음 판정부터 키 없음으로 실패한다.
        let judge = JevClient(key: { @MainActor [weak store] in store?.loadJevKey() })
        model.attachWatcher(
            runner: runner, store: briefingStore, directory: briefingDirectory, memory: memoryStore, judge: judge, teamGuesser: judge
        )
        let memoryFeed = MemoryFeed(store: memoryStore) { [weak model] in model?.now ?? Date() }
        let memoryWindow = MemoryWindowController(feed: memoryFeed)
        let accounts = RunnerAccounts(runner: runner)
        // 감시기는 메일 계정이 저장돼 있고 브리핑에 포함할 때만 메일을 읽는다. 메일 설정이 바뀔 때마다 바꾼다.
        rerunOnChange { [weak model, weak mail] in
            model?.watcher?.mailSource = mail?.source()
        }
        let onboardingWindow = OnboardingWindowController(model: model, accounts: accounts, mail: mail) {
            (try? await notifier.requestAuthorization()) ?? false
        }
        let briefingFeed = BriefingFeed(store: briefingStore, memory: memoryFeed, model: model)
        let slack = SlackConnection(loadBriefings: { [weak model] in
            guard let model else { return [] }
            let today = LocalDay(containing: model.now, in: .current)
            return (try? await briefingStore.record(for: today))?.briefings ?? []
        })
        let settingsWindow = SettingsWindowController(model: model, briefing: BriefingTabContext(
            accounts: accounts,
            retention: RetentionEditor(model: model, store: briefingStore) { [weak briefingFeed] in
                await briefingFeed?.reload()
            },
            openOnboarding: { [weak onboardingWindow] in onboardingWindow?.show() },
            slack: slack,
            mail: mail,
            jev: jev,
            openMemory: { [weak memoryWindow] in Task { await memoryWindow?.show() } }
        ))
        // 브리핑 탭에서 창을 열 때는 패널을 닫는다. 패널이 창보다 위에 떠 있기 때문이다.
        let briefingTab = BriefingTab(
            feed: briefingFeed,
            openSettings: { [weak self, weak settingsWindow] in
                self?.panel?.close()
                settingsWindow?.show()
            },
            briefNow: { [weak model] in model?.briefFullNow() },
            checkNow: { [weak model] in model?.briefNow() },
            openMemory: { [weak self, weak memoryWindow] in
                self?.panel?.close()
                Task { await memoryWindow?.show() }
            },
            openSource: { [weak model] url in model?.openSourceLink(url) }
        )
        // 감시기가 저장한 브리핑과 보탠 메모리가 브리핑 탭에 바로 보이게 한다.
        model.onBriefingStored = { [weak briefingFeed] in
            Task { await briefingFeed?.reload() }
        }
        // 브리핑 탭의 켜짐·꺼짐 표시는 설정을 따라간다.
        rerunOnChange { [weak model, weak briefingFeed] in
            guard let model, let briefingFeed else { return }
            briefingFeed.status = model.briefing.status
        }
        let statusItem = StatusItemController(model: model) { [weak self] in
            self?.panel?.toggle()
        }
        let panel = PanelController(
            model: model,
            briefing: briefingTab,
            anchorWindow: { [weak statusItem] in statusItem?.anchorWindow },
            perform: { [weak self] in self?.perform($0) }
        )
        panel.onVisibilityChange = { [weak statusItem] in statusItem?.setHighlighted($0) }
        notifier.onOpen = { [weak self] target in self?.open(target) }

        self.model = model
        self.settingsWindow = settingsWindow
        self.onboardingWindow = onboardingWindow
        self.memoryWindow = memoryWindow
        self.statusItem = statusItem
        self.panel = panel
        model.start()

        #if DEBUG
        if DebugConsole.isEnabled {
            let console = DebugConsole(
                model: model,
                statusItem: statusItem,
                panel: panel,
                settingsWindow: settingsWindow,
                briefingTab: briefingTab,
                onboardingWindow: onboardingWindow,
                memoryWindow: memoryWindow
            )
            console.start()
            self.console = console
            return
        }
        #endif
        // On first run the menu bar item may be hidden, so the user is not left to find it.
        if model.state == .needsSetup {
            settingsWindow.show()
        }
    }

    /// A menu bar manager or a full bar can hide the status item, and then launching the app
    /// again from Finder, Spotlight or Launchpad is the only way back in.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if model?.state == .needsSetup {
            settingsWindow?.show()
        } else {
            panel?.open()
        }
        return false
    }

    private func perform(_ action: PanelAction) {
        // Refreshing keeps the panel open so the user sees the list update. 업무를 숨기거나 고칠
        // 때도 패널은 그대로 둔다. 여러 건을 이어서 정리하고, 고친 결과와
        // 되돌리기를 패널 안의 카드로 보여 주기 때문이다. 탭을 바꿀 때도 그대로 둔다.
        let keepsPanelOpen = switch action {
        case .refresh, .hide, .beginEdit, .pickDue, .changeDue, .complete, .undoDueChange, .dismissEdit, .setSort,
             .openBriefing, .showTasks: true
        default: false
        }
        if !keepsPanelOpen {
            panel?.close()
        }
        switch action {
        case .refresh:
            model?.refresh(.manual)
        case .openTask(let task):
            if let url = model?.webURL(for: task) { NSWorkspace.shared.open(url) }
        case .hide(let task, let option):
            model?.hide(task, option)
        case .openHiddenTasks:
            settingsWindow?.show(tab: .filter)
        case .beginEdit(let edit):
            model?.beginEdit(edit)
        case .pickDue(let task):
            pickDue(for: task)
        case .changeDue(let task, let due):
            model?.changeDue(of: task, to: due)
        case .complete(let task, let comment):
            model?.complete(task, comment: comment)
        case .undoDueChange:
            model?.undoDueChange()
        case .dismissEdit:
            model?.dismissEdit()
        case .setSort(let sort):
            model?.setSort(sort)
        case .openDooray:
            if let url = model?.settings.webBase { NSWorkspace.shared.open(url) }
        case .openSettings:
            settingsWindow?.show()
        case .openBriefing:
            // 읽지 않은 브리핑이 있으면 그 브리핑으로 스크롤한다. 문제 상태가 가려도 읽지 않은 브리핑은 남아 있다.
            if let unread = model?.briefingMonitor.unread, let id = unread.briefingID {
                Task { await panel?.showBriefing(day: unread.day, focus: id) }
            } else {
                Task { await panel?.showBriefing() }
            }
        case .showTasks:
            panel?.select(.tasks)
        case .update:
            if let release = model?.update.release { NSWorkspace.shared.open(release.downloadURL) }
        case .quit:
            NSApp.terminate(nil)
        }
    }

    /// 날짜 고르기 알럿을 띄우고, 고르면 마감을 바꾼다.
    func pickDue(for task: DoorayTask) {
        guard let model else { return }
        DueDateAlert.show(for: task, now: model.now) { [weak self] due in
            // 알럿이 닫히면 패널이 다시 키 입력을 받는다. 다른 앱으로 초점을 넘기면 패널이 닫히므로 넘기지 않는다.
            self?.panel?.visibleWindow?.makeKey()
            if let due { self?.model?.changeDue(of: task, to: due) }
        }
    }

    /// 사용자가 누른 알림이 가리키는 곳을 연다. 브리핑 알림이면 패널의 브리핑 탭에서 그 브리핑을 보인다.
    private func open(_ target: NotificationTarget) {
        switch target {
        case .briefing(let id, let day):
            Task { await panel?.showBriefing(day: day, focus: id) }
        case .settings:
            panel?.close()
            settingsWindow?.show()
        }
    }

    /// Debug 실행은 `TODOORAY_BRIEFINGS`로 임시 폴더를 가리켜 실제 브리핑 기록을 건드리지 않는다.
    private static func briefingDirectory() -> URL {
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["TODOORAY_BRIEFINGS"], !path.isEmpty {
            return URL(filePath: path, directoryHint: .isDirectory)
        }
        #endif
        return BriefingStore.standardDirectory
    }

    /// 처음 한 번 가져올 기존 브리핑의 메모리 파일(정한 것 2). Debug 실행에서 `TODOORAY_BRIEFINGS`를 쓰면
    /// `DOORAY_BRIEFING_MEMORY`로 가리킨 파일만 가져와, 실제 기존 메모리를 읽지 않는다.
    private static func legacyMemoryFile() -> URL? {
        let environment = ProcessInfo.processInfo.environment
        #if DEBUG
        if environment["TODOORAY_BRIEFINGS"]?.isEmpty == false, environment["DOORAY_BRIEFING_MEMORY"]?.isEmpty != false {
            return nil
        }
        #endif
        return LegacyMemory.file(environment: environment, home: LegacyBriefing.homeFolder())
    }

    /// 실행기의 작업 폴더. Debug 실행에서 `TODOORAY_BRIEFINGS`를 쓰면 그 옆의 `runner` 폴더다.
    private static func runnerDirectory() -> URL {
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["TODOORAY_BRIEFINGS"], !path.isEmpty {
            return URL(filePath: path, directoryHint: .isDirectory).deletingLastPathComponent().appending(path: "runner")
        }
        #endif
        return (try? Runner.applicationSupportDirectory())
            ?? URL.applicationSupportDirectory.appending(path: "ToDooray/runner", directoryHint: .isDirectory)
    }

    #if DEBUG
    /// `TODOORAY_NOW`가 있으면 시계를 그 시각에 멈춘다.
    private static func frozenNow() -> Date? {
        ProcessInfo.processInfo.environment["TODOORAY_NOW"].flatMap { try? Date.ISO8601FormatStyle().parse($0) }
    }
    #endif

    /// An accessory app never shows this menu, but without it ⌘V, ⌘C and ⌘W do nothing in
    /// the settings window.
    private static func makeMainMenu() -> NSMenu {
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "ToDooray 종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let editMenu = NSMenu(title: "편집")
        editMenu.addItem(withTitle: "실행 취소", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "오려두기", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "복사", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "붙여넣기", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "전체 선택", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let windowMenu = NSMenu(title: "윈도우")
        windowMenu.addItem(withTitle: "닫기", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        let mainMenu = NSMenu()
        for submenu in [appMenu, editMenu, windowMenu] {
            let item = NSMenuItem()
            item.submenu = submenu
            mainMenu.addItem(item)
        }
        return mainMenu
    }
}
