import DooraySync
import Foundation

/// The last successful sync. It stores no urgency: that is derived from the time at render.
struct Snapshot: Equatable {
    let tasks: [DoorayTask]
    /// Every project I belong to, so the filter can list one before it has a task.
    let projects: [DoorayProject]
    let fetchedAt: Date

    /// 패널에서 고친 업무 하나를 바꾼 목록. 목록에 없는 업무면 그대로다.
    func replacing(_ task: DoorayTask) -> Snapshot {
        Snapshot(tasks: tasks.map { $0.id == task.id ? task : $0 }, projects: projects, fetchedAt: fetchedAt)
    }

    /// 패널에서 완료한 업무를 뺀 목록.
    func removing(taskID: String) -> Snapshot {
        Snapshot(tasks: tasks.filter { $0.id != taskID }, projects: projects, fetchedAt: fetchedAt)
    }
}

enum AppState: Equatable {
    /// No token or no web address saved. No polling.
    case needsSetup
    case loading
    case loaded(Snapshot)
    /// The latest sync failed and the previous list is still shown.
    case stale(Snapshot, DoorayError)
    /// No sync has succeeded yet, so there is no list to keep.
    case failed(DoorayError)
    /// 401. Polling stops until the settings change.
    case authFailed

    var snapshot: Snapshot? {
        switch self {
        case .loaded(let snapshot), .stale(let snapshot, _): snapshot
        case .needsSetup, .loading, .failed, .authFailed: nil
        }
    }

    enum Event: Equatable {
        /// Settings were loaded or saved. `complete` means a token and a web address exist.
        case configured(complete: Bool)
        case synced(Result<OpenTasks, DoorayError>, at: Date)
        /// 패널에서 업무의 마감을 바꿨다. 다음 동기화를 기다리지 않고 목록에 반영한다.
        case taskChanged(DoorayTask)
        /// 패널에서 업무를 완료했다. 열린 업무가 아니므로 목록에서 뺀다.
        case taskClosed(id: String)
    }

    /// The only way the state changes.
    func reduced(by event: Event) -> AppState {
        switch event {
        case .configured(let complete):
            // A new identity always restarts from loading: the old list may not be mine.
            return complete ? .loading : .needsSetup

        case .synced(let result, let date):
            switch (self, result) {
            case (.needsSetup, _), (_, .failure(.cancelled)):
                return self
            case (_, .success(let open)):
                return .loaded(Snapshot(tasks: open.tasks, projects: open.projects, fetchedAt: date))
            case (_, .failure(.unauthorized)), (.authFailed, .failure):
                return .authFailed
            case (.loaded(let snapshot), .failure(let error)), (.stale(let snapshot, _), .failure(let error)):
                return .stale(snapshot, error)
            case (.loading, .failure(let error)), (.failed, .failure(let error)):
                return .failed(error)
            }

        case .taskChanged(let task):
            return updatingSnapshot { $0.replacing(task) }

        case .taskClosed(let id):
            return updatingSnapshot { $0.removing(taskID: id) }
        }
    }

    /// 목록이 있는 상태에서만 목록을 고친다. 실패 표시(`stale`)는 그대로 둔다.
    private func updatingSnapshot(_ change: (Snapshot) -> Snapshot) -> AppState {
        switch self {
        case .loaded(let snapshot): .loaded(change(snapshot))
        case .stale(let snapshot, let error): .stale(change(snapshot), error)
        case .needsSetup, .loading, .failed, .authFailed: self
        }
    }
}

enum RefreshReason: Equatable, CaseIterable {
    case launch, settingsSaved, timer, panelOpened, wake, manual
}

enum RefreshPolicy {
    static let pollInterval: TimeInterval = 5 * 60
    static let panelFreshness: TimeInterval = 30
    /// The network is often not up yet right after wake.
    static let wakeDelay: TimeInterval = 5

    /// Whether the refresh button can do anything in this state. Timing is left out: a manual
    /// refresh ignores how recently the last sync ended.
    static func acceptsManualRefresh(state: AppState) -> Bool {
        shouldSync(.manual, state: state, inFlight: false, lastAttemptEnd: nil, now: .distantPast)
    }

    /// Level-triggered. A heartbeat asks every minute, so a missed timer or a long sleep can
    /// delay a sync but never lose it. `lastAttemptEnd` counts failures too, so opening the
    /// panel repeatedly does not hammer a failing server.
    static func shouldSync(
        _ reason: RefreshReason,
        state: AppState,
        inFlight: Bool,
        lastAttemptEnd: Date?,
        now: Date
    ) -> Bool {
        if inFlight { return false }
        switch state {
        case .needsSetup: return false
        case .authFailed: return reason == .settingsSaved
        case .loading, .loaded, .stale, .failed: break
        }
        guard let lastAttemptEnd else { return true }
        let elapsed = now.timeIntervalSince(lastAttemptEnd)
        switch reason {
        case .launch, .settingsSaved, .wake, .manual: return true
        case .timer: return elapsed >= pollInterval
        case .panelOpened: return elapsed > panelFreshness
        }
    }
}
