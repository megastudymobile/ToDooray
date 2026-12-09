import AppKit
import Briefing
import DooraySync
import Observation

/// Owns the app state, the sync lifecycle and the update check. It is the only writer of
/// `state`, `now`, `settings`, `filter`, `display`, `taskEdit`, `milestoneLoads`, `update` and `briefing`. Views,
/// the status item, the panel and the debug console read them.
@MainActor
@Observable
final class AppModel {
    private(set) var state: AppState = .needsSetup
    /// The render clock. It ticks on minute boundaries, on wake and when the system clock,
    /// time zone or day changes.
    private(set) var now: Date
    private(set) var settings: Settings
    private(set) var filter: TaskFilter
    /// 직접 숨긴 업무, 오래 밀린 업무의 기준, 목록 정렬. 바꾸는 곳은 `hide`, `unhide`, `setStaleAfterDays`,
    /// `setSort`와 동기화 뒤의 정리뿐이다.
    private(set) var display: TaskDisplay
    /// 패널에서 Dooray 업무를 고치는 흐름. 없으면 패널에 카드가 없다.
    private(set) var taskEdit: TaskEdit?
    /// 브리핑 탭의 값. 바꾸는 곳은 `setBriefing`뿐이다.
    private(set) var briefing: BriefingPreferences
    /// Keyed by project id. Filled only while the settings window shows a project's
    /// milestones, never by the poll.
    private(set) var milestoneLoads: [String: MilestoneLoad] = [:]

    enum MilestoneLoad: Equatable {
        case loading(Task<Void, Never>)
        case loaded([Milestone])
        case failed(DoorayError)
    }

    private(set) var update: UpdateStatus = .unknown
    /// When the last update check ended, failed or not. Observed so the debug console prints
    /// a state line even when a failed check changes nothing else.
    private(set) var lastUpdateCheckEnd: Date?
    var currentVersion: AppVersion? { feed?.currentVersion }

    /// 브리핑 상태와 알림 규칙. `handleBriefing`만 바꾼다.
    private(set) var briefingMonitor = BriefingMonitor()
    /// 메뉴바와 패널이 그리는 브리핑 상태.
    var briefingState: BriefingState { briefingMonitor.state }
    /// 패널 머리의 미확인 브리핑 수. 브리핑이 꺼져 있으면 nil이라 숨긴다.
    var unreadBriefingCount: Int? { briefing.enabled ? briefingMonitor.unreadCount : nil }
    @ObservationIgnored let notifier: Notifier?

    @ObservationIgnored private let store: SettingsStore
    @ObservationIgnored private let feed: ReleaseFeed?
    @ObservationIgnored private var updateTask: Task<Void, Never>?
    @ObservationIgnored private let launchedAt = Date()
    @ObservationIgnored private var clock: () -> Date
    @ObservationIgnored private var client: DoorayClient?
    @ObservationIgnored private var syncTask: Task<Void, Never>? {
        didSet { isSyncing = syncTask != nil }
    }
    /// Mirrors `syncTask` so views can show progress.
    private(set) var isSyncing = false
    var canRefresh: Bool { RefreshPolicy.acceptsManualRefresh(state: state) }
    @ObservationIgnored private var lastAttemptEnd: Date?
    /// Bumped on every identity change. A result from an older generation is dropped even if
    /// its task ignored cancellation.
    @ObservationIgnored private var generation = 0
    /// 업무 고치기가 끝날 때마다 하나씩 는다. 그동안 돌던 동기화의 목록은 고치기 전의 것일 수 있다.
    @ObservationIgnored private var finishedEdits = 0
    /// True from sleep until shortly after wake.
    @ObservationIgnored private var suspended = false
    @ObservationIgnored private var heartbeat: Task<Void, Never>?
    @ObservationIgnored private var wakeTask: Task<Void, Never>?
    /// 실시간 브리핑과 오늘 전체 브리핑을 돌리는 감시기. `attachWatcher` 전에는 없다.
    @ObservationIgnored private(set) var watcher: Watcher?
    /// 감시기가 브리핑을 저장했다. 브리핑 탭이 기록을 다시 읽는다.
    @ObservationIgnored var onBriefingStored: (() -> Void)?
    #if DEBUG
    /// 디버그 콘솔이 감시기의 일을 한 줄씩 출력한다.
    @ObservationIgnored var onWatchEvent: ((WatchEvent) -> Void)?
    /// 디버그 콘솔이 원문을 실제로 열지 않고 열 주소만 출력한다.
    @ObservationIgnored var onOpenSource: ((URL) -> Void)?
    /// 시계가 멈춰 있으면 분 단위 heartbeat는 감시기를 돌리지 않는다. 같은 시각을 되풀이해 읽을
    /// 뿐이기 때문이다. 콘솔의 `briefing tick`이 시계를 옮기며 돌린다.
    @ObservationIgnored private var clockFrozen = false
    #endif

    init(store: SettingsStore, feed: ReleaseFeed?, notifier: Notifier? = nil, clock: @escaping () -> Date = Date.init) {
        self.store = store
        self.feed = feed
        self.notifier = notifier
        self.clock = clock
        now = clock()
        settings = store.load()
        filter = store.loadFilter()
        display = store.loadDisplay()
        briefing = store.loadBriefing()
    }

    func start() {
        adoptIdentity(reason: .launch)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(UpdatePolicy.launchDelay))
            self?.checkForUpdate()
        }
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                let secondsIntoMinute = Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 60)
                try? await Task.sleep(for: .seconds(60 - secondsIntoMinute))
                self?.tick()
            }
        }
        observeSystem()
    }

    /// Asks for a sync. `RefreshPolicy` decides whether one runs, and a sync in flight makes
    /// every request a no-op.
    func refresh(_ reason: RefreshReason) {
        guard !suspended || reason == .manual, let client,
              RefreshPolicy.shouldSync(
                  reason,
                  state: state,
                  inFlight: syncTask != nil,
                  lastAttemptEnd: lastAttemptEnd,
                  now: clock()
              )
        else { return }

        let generation = generation
        let editsAtStart = finishedEdits
        syncTask = Task { [weak self] in
            let result: Result<OpenTasks, DoorayError>
            do throws(DoorayError) {
                result = .success(try await client.fetchOpenTasks())
            } catch {
                result = .failure(error)
            }
            guard let self, generation == self.generation else { return }
            let finishedAt = self.clock()
            self.syncTask = nil
            // 동기화하는 동안 패널에서 업무를 고쳤다. 받은 목록이 고치기 전의 것일 수 있으니 버리고 다시 받는다.
            if case .success = result, editsAtStart != self.finishedEdits {
                self.refresh(.manual)
                return
            }
            if result != .failure(.cancelled) {
                self.lastAttemptEnd = finishedAt
            }
            self.apply(.synced(result, at: finishedAt))
        }
    }

    enum SaveError: Error, Equatable {
        case invalid(SettingsDraft.Problem)
        case keychain(OSStatus)
    }

    func save(_ draft: SettingsDraft) throws(SaveError) {
        let new: Settings
        switch draft.validated(keeping: settings) {
        case .success(let validated): new = validated
        case .failure(let problem): throw .invalid(problem)
        }
        do {
            try store.save(new)
        } catch {
            throw .keychain(error.status)
        }
        let identityChanged = new.apiBase != settings.apiBase || new.token != settings.token
        settings = new
        // A new web address alone only changes links, so a list on screen stays.
        if identityChanged || state.snapshot == nil {
            adoptIdentity(reason: .settingsSaved)
        }
    }

    func setFilter(_ filter: TaskFilter) {
        self.filter = filter
        store.saveFilter(filter)
    }

    /// 패널의 우클릭 메뉴. 업무 하나를 고른 기간 동안 숨긴다.
    func hide(_ task: DoorayTask, _ option: TaskDisplay.HideOption) {
        var next = display
        next.hide(task, option, now: now, calendar: .current)
        setDisplay(next)
    }

    /// 설정 창의 "다시 보기".
    func unhide(_ taskID: String) {
        var next = display
        next.unhide(taskID)
        setDisplay(next)
    }

    /// 설정 창의 "모두 다시 보기".
    func unhideAll() {
        var next = display
        next.hidden = [:]
        setDisplay(next)
    }

    /// 패널의 정렬 메뉴.
    func setSort(_ sort: TaskSort) {
        var next = display
        next.sort = sort
        setDisplay(next)
    }

    /// nil이면 오래 밀린 업무를 접지 않는다.
    func setStaleAfterDays(_ days: Int?) {
        var next = display
        next.staleAfterDays = days
        setDisplay(next)
    }

    private func setDisplay(_ display: TaskDisplay) {
        guard display != self.display else { return }
        self.display = display
        store.saveDisplay(display)
    }

    // MARK: 업무 고치기

    /// "날짜 고르기…"나 "완료로 바꾸기…"의 카드를 연다. 보내는 중에는 열지 않는다.
    func beginEdit(_ edit: TaskEdit) {
        guard taskEdit?.isSending != true else { return }
        taskEdit = edit
    }

    /// 카드의 취소·닫기. 보내는 중인 카드는 닫지 않는다.
    func dismissEdit() {
        guard taskEdit?.isSending != true else { return }
        taskEdit = nil
    }

    /// 업무의 마감을 바꾼다. nil이면 마감을 없앤다.
    @discardableResult
    func changeDue(of task: DoorayTask, to due: Date?) -> Task<Void, Never> {
        send(task, .changeDue) { client throws(TaskEdit.Failure) in
            do throws(DoorayError) {
                return .moved(before: task, after: try await client.changeDueDate(of: task, to: due))
            } catch {
                throw TaskEdit.Failure(action: .changeDue, error: error)
            }
        }
    }

    /// 방금 바꾼 마감을 원래대로 돌린다.
    @discardableResult
    func undoDueChange() -> Task<Void, Never> {
        guard case .finished(.moved(let before, let after)) = taskEdit else { return Task {} }
        return send(after, .undoDue) { client throws(TaskEdit.Failure) in
            do throws(DoorayError) {
                return .restored(try await client.changeDueDate(of: after, to: before.dueDate))
            } catch {
                throw TaskEdit.Failure(action: .undoDue, error: error)
            }
        }
    }

    /// 업무를 완료로 바꾼다. 댓글이 있으면 먼저 남긴다. 댓글을 못 남기면 완료하지 않는다.
    @discardableResult
    func complete(_ task: DoorayTask, comment: String) -> Task<Void, Never> {
        let comment = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        return send(task, .complete) { client throws(TaskEdit.Failure) in
            var commented = false
            do throws(DoorayError) {
                if !comment.isEmpty {
                    try await client.addComment(to: task, markdown: comment)
                    commented = true
                }
                try await client.markDone(task)
                return .completed(task)
            } catch {
                throw TaskEdit.Failure(action: .complete, error: error, commented: commented)
            }
        }
    }

    /// 고치기 하나를 보내고 결과를 목록과 카드에 반영한다. 다른 고치기를 보내는 중이면 아무것도 하지 않는다.
    private func send(
        _ task: DoorayTask,
        _ action: TaskEdit.Action,
        _ work: @escaping @Sendable (DoorayClient) async throws(TaskEdit.Failure) -> TaskEdit.Outcome
    ) -> Task<Void, Never> {
        guard taskEdit?.isSending != true, let client else { return Task {} }
        taskEdit = .sending(task, action)
        let generation = generation
        return Task { [weak self] in
            let result: Result<TaskEdit.Outcome, TaskEdit.Failure>
            do throws(TaskEdit.Failure) {
                result = .success(try await work(client))
            } catch {
                result = .failure(error)
            }
            // 그사이 토큰이나 주소가 바뀌었으면 이전 계정의 결과이므로 버린다.
            guard let self, generation == self.generation else { return }
            self.finishedEdits += 1
            switch result {
            case .success(let outcome):
                switch outcome {
                case .moved(_, let after), .restored(let after):
                    self.apply(.taskChanged(after))
                case .completed(let done):
                    self.apply(.taskClosed(id: done.id))
                }
                self.taskEdit = .finished(outcome)
            case .failure(let failure):
                self.taskEdit = .failed(task, failure)
            }
        }
    }

    func setBriefing(_ briefing: BriefingPreferences) {
        self.briefing = briefing
        store.saveBriefing(briefing)
        // 끄기와 켜기가 다음 heartbeat를 기다리지 않고 메뉴바에 보이게 한다.
        scheduledBriefingTick()
    }

    /// 브리핑 감시기를 붙인다. `start` 전에 한 번 부른다. `directory`는 `briefingStore`의 폴더이고,
    /// 감시 커서를 그 안에 둔다. `memory`는 판단 맥락을 읽고 전체 브리핑의 제안을 보탠다. `judge`는
    /// 실시간 설정의 Jev 판정이 켜져 있을 때 메신저 메시지의 트리거를 정한다. `teamGuesser`는 같은 때
    /// 전체 브리핑 뒤 확인 요청의 소속을 추정한다.
    func attachWatcher(
        runner: any BriefingRunning, store briefingStore: BriefingStore, directory: URL, memory: MemoryStore? = nil,
        judge: (any TriggerJudging)? = nil, teamGuesser: (any TeamGuessing)? = nil
    ) {
        let watcher = Watcher(
            runner: runner,
            store: briefingStore,
            cursorFile: BriefingCursorFile(directory: directory),
            memory: memory,
            judge: judge,
            teamGuesser: teamGuesser,
            clock: { [weak self] in self?.clock() ?? Date() }
        )
        watcher.onEvent = { [weak self] event in self?.receive(event) }
        self.watcher = watcher
    }

    /// 감시기가 지금 따르는 설정.
    var watchConfig: WatchConfig {
        let isOn = briefing.enabled && briefing.onboarded
        return WatchConfig(isOn: isOn && briefing.settings.realtime.enabled, fullOn: isOn, settings: briefing.settings)
    }

    /// 패널의 "지금 확인". 대기 시간을 건너뛰고 지금 확인해서 새 요청이 있으면 바로 실시간 브리핑을
    /// 실행한다. 실행 중이면 아무것도 하지 않는다.
    @discardableResult
    func briefNow() -> Task<Bool, Never> {
        guard !suspended, let watcher, let client else { return Task { false } }
        let config = watchConfig
        return Task { await watcher.runNow(config: config, sources: client) }
    }

    /// 브리핑 탭의 "지금 브리핑". 일정을 기다리지 않고 오늘 전체 브리핑을 지금 실행한다. 실행 중이면
    /// 아무것도 하지 않는다.
    @discardableResult
    func briefFullNow() -> Task<Bool, Never> {
        guard !suspended, let watcher, let client else { return Task { false } }
        let config = watchConfig
        return Task { await watcher.runFullNow(config: config, sources: client) }
    }

    var filterChoices: [ProjectChoice] {
        filter.choices(
            tasks: state.snapshot?.tasks ?? [],
            projects: state.snapshot?.projects ?? [],
            loadedMilestones: milestoneLoads.compactMapValues { load in
                if case .loaded(let milestones) = load { milestones } else { nil }
            }
        )
    }

    /// Starts loading a project's milestones unless they are loaded or loading, and returns
    /// the load for a caller that waits for it to settle. A failed load starts again, which is
    /// the retry.
    @discardableResult
    func loadMilestones(of projectID: String) -> Task<Void, Never> {
        switch milestoneLoads[projectID] {
        case .loading(let task): return task
        case .loaded: return Task {}
        case .failed, nil: break
        }
        guard let client else { return Task {} }
        let generation = generation
        let task = Task { [weak self] in
            let result: Result<[Milestone], DoorayError>
            do throws(DoorayError) {
                result = .success(try await client.fetchMilestones(projectID: projectID))
            } catch {
                result = .failure(error)
            }
            guard let self, generation == self.generation else { return }
            self.milestoneLoads[projectID] = switch result {
            case .success(let milestones): .loaded(milestones)
            case .failure(.cancelled): nil
            case .failure(let error): .failed(error)
            }
        }
        milestoneLoads[projectID] = .loading(task)
        return task
    }

    /// Called each time the settings window opens, so milestones added or closed in Dooray
    /// since the last look show up. Loads in flight are kept and not started twice.
    func reloadMilestones() {
        milestoneLoads = milestoneLoads.filter { _, load in
            if case .loading = load { true } else { false }
        }
        for (projectID, selection) in filter.projects ?? [:] where selection.milestones != nil {
            loadMilestones(of: projectID)
        }
    }

    /// 감시기가 브리핑 상태를 바꾼다. 상태가 정한 알림을 `style` 방식으로 보내고, 그 결과를 기다릴 수
    /// 있는 작업을 돌려준다.
    @discardableResult
    func handleBriefing(_ event: BriefingEvent, notify style: NotifyStyle = .summary) -> Task<[NotificationPost], Never> {
        let alerts = briefingMonitor.handle(event, now: clock(), timeZone: .current)
        guard let notifier, !alerts.isEmpty else { return Task { [] } }
        return Task {
            var posts: [NotificationPost] = []
            for alert in alerts {
                posts.append(await notifier.post(alert, style: style))
            }
            return posts
        }
    }

    /// 앱 시계의 지금. `now`와 달리 분마다 기다리지 않아 초 단위 표시에 쓴다. 관찰되지 않으므로
    /// 부르는 쪽이 다시 그릴 때를 정한다.
    var currentTime: Date { clock() }

    func webURL(for task: DoorayTask) -> URL? {
        settings.webBase.map(task.webURL(tenant:))
    }

    /// 브리핑 카드의 원문을 연다. 메신저·Slack 주소는 그 앱이 있으면 앱으로 바로 열고, 앱이 없거나
    /// 앱 주소에 필요한 값(메신저는 내 멤버 ID, Slack은 팀 ID)을 얻지 못하면 브라우저로 연다.
    func openSourceLink(_ url: URL) {
        if SourceLinks.isSlack(url) {
            open(slackAppURL(for: url) ?? url)
            return
        }
        guard SourceLinks.isMessenger(url), Self.hasApp(scheme: SourceLinks.messengerAppScheme), let client else {
            open(url)
            return
        }
        Task {
            let memberID = try? await client.myMemberID()
            let appURL = memberID.flatMap { SourceLinks.messengerAppURL(for: url, memberID: $0) }
            open(appURL ?? url)
        }
    }

    /// Slack 웹 주소의 Slack 앱 주소. 앱이 없거나 설정한 워크스페이스의 팀 ID를 찾지 못하면 nil.
    private func slackAppURL(for url: URL) -> URL? {
        guard Self.hasApp(scheme: SourceLinks.slackAppScheme),
              let teamID = SlackTeams.teamID(workspace: briefing.settings.slack.workspace)
        else { return nil }
        return SourceLinks.slackAppURL(for: url, teamID: teamID)
    }

    private func open(_ url: URL) {
        #if DEBUG
        if let onOpenSource {
            onOpenSource(url)
            return
        }
        #endif
        NSWorkspace.shared.open(url)
    }

    /// 이 scheme의 주소를 열 앱이 이 Mac에 있는가.
    private static func hasApp(scheme: String) -> Bool {
        guard let probe = URL(string: "\(scheme)://") else { return false }
        return NSWorkspace.shared.urlForApplication(toOpen: probe) != nil
    }

    #if DEBUG
    /// 디버그 콘솔이 브리핑 상태를 바로 넣는다. 알림은 보내지 않는다.
    func forceBriefing(_ state: BriefingState) {
        briefingMonitor.force(state)
    }

    func freezeClock(at date: Date) {
        clock = { date }
        now = date
        clockFrozen = true
    }

    /// 콘솔의 `briefing tick`. 시계를 `date`로 옮겨 heartbeat를 한 번 돌리고, 그 동기화와 감시 확인,
    /// 그 틱이 시작한 실행이 끝날 때까지 기다린다.
    func debugHeartbeat(at date: Date) async {
        freezeClock(at: date)
        refresh(.timer)
        let sync = syncTask
        await tickBriefing()?.value
        await sync?.value
        await watcher?.waitForRun()
    }
    #endif

    /// 감시기의 일을 메뉴바·패널 상태와 알림으로 바꾼다.
    private func receive(_ event: WatchEvent) {
        #if DEBUG
        onWatchEvent?(event)
        #endif
        if case .delivered = event { onBriefingStored?() }
        guard let mapped = BriefingEvent(event, nextFull: watcher?.nextFullRun(config: watchConfig)) else { return }
        handleBriefing(mapped, notify: briefing.settings.realtime.notify)
    }

    /// heartbeat, 깨어남, 설정 변경이 부른다.
    private func scheduledBriefingTick() {
        #if DEBUG
        if clockFrozen { return }
        #endif
        tickBriefing()
    }

    /// 감시기 틱 하나를 시작한다. 잠자는 중이거나 Dooray 연결이 없으면 하지 않는다.
    @discardableResult
    private func tickBriefing() -> Task<Void, Never>? {
        guard !suspended, let watcher, let client else { return nil }
        let config = watchConfig
        return Task { await watcher.tick(config: config, sources: client) }
    }

    private func adoptIdentity(reason: RefreshReason) {
        generation += 1
        taskEdit = nil
        syncTask?.cancel()
        syncTask = nil
        lastAttemptEnd = nil
        for case .loading(let task) in milestoneLoads.values {
            task.cancel()
        }
        milestoneLoads = [:]
        client = settings.isComplete ? settings.token.map { DoorayClient(apiBase: settings.apiBase, token: $0) } : nil
        apply(.configured(complete: settings.isComplete))
        refresh(reason)
    }

    private func apply(_ event: AppState.Event) {
        state = state.reduced(by: event)
        // 완료되어 사라진 업무, 기간이 끝난 업무, 마감이 바뀐 업무의 숨김을 지운다. 열린 업무 전체를 새로
        // 받은 성공한 동기화에서만 정리한다.
        if case .synced(.success(let open), _) = event {
            setDisplay(display.pruned(openTasks: open.tasks, now: clock()))
        }
    }

    private func tick() {
        now = clock()
        refresh(.timer)
        checkForUpdate()
        scheduledBriefingTick()
    }

    /// Timed with the real clock, not `clock`, which a Debug run may have frozen.
    private func checkForUpdate() {
        guard !suspended, let feed,
              UpdatePolicy.shouldCheck(inFlight: updateTask != nil, launchedAt: launchedAt, lastAttemptEnd: lastUpdateCheckEnd, now: Date())
        else { return }
        updateTask = Task { [weak self] in
            let latest = await feed.latest()
            guard let self else { return }
            self.updateTask = nil
            self.lastUpdateCheckEnd = Date()
            if let latest {
                self.update = UpdateStatus(latest: latest, current: feed.currentVersion)
            }
        }
    }

    private func observeSystem() {
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.willSleep() }
        }
        workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.didWake() }
        }
        for name in [Notification.Name.NSSystemClockDidChange, .NSSystemTimeZoneDidChange, .NSCalendarDayChanged] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
        }
    }

    private func willSleep() {
        suspended = true
        wakeTask?.cancel()
        syncTask?.cancel()
    }

    private func didWake() {
        now = clock()
        wakeTask?.cancel()
        wakeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(RefreshPolicy.wakeDelay))
            guard let self, !Task.isCancelled else { return }
            self.suspended = false
            self.refresh(.wake)
            self.scheduledBriefingTick()
        }
    }
}

/// Runs `render` now and again whenever an observable property it read changes.
@MainActor
func rerunOnChange(_ render: @escaping @MainActor () -> Void) {
    withObservationTracking {
        render()
    } onChange: {
        Task { @MainActor in rerunOnChange(render) }
    }
}
