// Author: JunyoungJung · 2026-12-02
import DooraySync
import Foundation
import os

// 실시간 브리핑과 오늘 전체 브리핑. 기존 감시(`watch_dooray.py`)의 한 틱을 앱의 분 단위 heartbeat로
// 옮겼고, 기존 예약 실행이 하던 전체 브리핑을 같은 틱에 얹었다. 일정을 따로 돌리는 스케줄러는 없다.
//
// 틱마다: 꺼졌거나 업무 시간 밖이면 아무것도 읽지 않는다. 켜져 있으면 먼저 전체 브리핑 차례인지
// 본다(`FullSchedule`). 차례이고 실행 중인 브리핑이 없으면 하루 전체를 모아 전체 브리핑을 시작하고
// 그 틱을 끝낸다. 대기 중인 실시간 요청보다 전체 브리핑이 먼저다. 아니면 실시간 감시를 한다: 메신저는
// 매번, 업무는 `taskPollMinutes`마다 확인하고, 규칙(`Triggers`)에 걸린 새 요청을 대기 목록에 넣는다.
// Jev 판정이 켜져 있으면 메신저 메시지는 규칙 대신 Jev 판정(`JevJudgment`)으로 트리거를 정한다.
// 대기 목록이 있고 마지막 실행에서 `cooldownMinutes`가 지났으면 사용자의 AI CLI로 실행해 브리핑을
// 저장한다. 실행은 종류와 관계없이 한 번에 하나이고, 실행 중에 차례가 온 일은 그 실행이 끝난 뒤의
// 틱을 기다린다.

/// 감시기가 두레이를 읽는 길. `DoorayClient`가 따른다. 앱은 작업 목록 동기화와 같은 클라이언트를
/// 넘겨, 429 대기를 함께 지킨다.
public protocol WatchSources: AnyObject, Sendable {
    func scanMessenger(since: [String: Date], defaultSince: Date, now: Date) async throws(DoorayError) -> MessengerScan
    func scanTaskChanges(since: Date, now: Date) async throws(DoorayError) -> TaskScan
    func myName() async throws(DoorayError) -> String
}

extension DoorayClient: WatchSources {}

/// 감시기가 AI를 실행하는 길. `Runner`가 따른다. `onActivity`는 실행 중의 진행을 받는다.
public protocol BriefingRunning: Sendable {
    func run(
        kind: RunnerKind, input: BriefingInput, settings: ModelChoice,
        onActivity: @escaping @Sendable (RunnerActivity) -> Void
    ) async -> Result<RunReport, RunFailure>
}

extension Runner: BriefingRunning {}

/// 틱마다 앱이 넘기는 설정.
public struct WatchConfig: Equatable, Sendable {
    /// 실시간 감시가 켜져 있다: 브리핑 사용, 처음 켜기 마침, 실시간 감시가 모두 켜져 있다.
    public var isOn: Bool
    /// 오늘 전체 브리핑이 켜져 있다: 브리핑 사용과 처음 켜기 마침. 실시간 감시를 꺼도 돈다.
    public var fullOn: Bool
    public var settings: BriefingSettings

    public init(isOn: Bool, fullOn: Bool = false, settings: BriefingSettings) {
        self.isOn = isOn
        self.fullOn = fullOn
        self.settings = settings
    }

    /// 둘 중 하나라도 켜져 있으면 감시기가 업무 시간에 깨어 있다.
    var isAwake: Bool { isOn || fullOn }
}

/// 감시기가 앱에 알리는 일. 앱이 메뉴바·패널 상태와 알림으로 바꾼다.
public enum WatchEvent: Equatable, Sendable {
    case turnedOff
    case outsideHours(nextStart: Date?)
    /// 업무 시간이지만 실시간 감시는 꺼져 있다. 다음 전체 브리핑을 기다린다.
    case waitingForFull
    /// 확인했고 대기 중인 요청이 없다.
    case checked(at: Date)
    /// 대기 중인 요청 수가 바뀌었다. `runAt`에 실행한다.
    case detected(count: Int, runAt: Date)
    case runStarted(count: Int, at: Date)
    /// 오늘 전체 브리핑을 시작했다. `slot`은 일정의 실행 시각이고, "지금 브리핑"이면 nil이다.
    case fullStarted(at: Date, slot: Date?)
    /// 만드는 중인 브리핑의 단계가 바뀌었다. 전체 브리핑은 수집을 시작할 때부터, 실시간 브리핑은
    /// `runStarted` 바로 뒤부터 온다. 실행이 끝나면 `delivered`·`runFailed`가, 전체 브리핑의 수집이
    /// 실패하면 `runAbandoned`가 뒤따른다.
    case progress(RunProgress)
    /// 전체 브리핑의 수집이 실패해 실행하지 않았다. 앞서 보낸 진행을 거둔다.
    case runAbandoned
    /// 실행이 브리핑을 냈고 저장했다. 할 일이 없을 수도 있다. 종류는 `Briefing.kind`다.
    case delivered(Briefing)
    /// 고른 모델·추론 강도로 시작하지 못해 실행기 기본값으로 실행했다. `delivered` 바로 뒤에 온다.
    case modelFellBack(ModelChoice)
    /// 실행이 브리핑을 내지 못했다. 대기 중인 요청은 남아 있고 대기 시간 뒤에 다시 실행한다. 전체
    /// 브리핑은 `FullSchedule.retryDelay` 뒤에 한 번 더 해 본다.
    case runFailed(RunFailure, runner: RunnerName, pending: Int)
    /// Dooray가 토큰을 받지 않는다. 다음 틱에 다시 확인한다.
    case doorayUnauthorized(pending: Int)
}

// MARK: - 상태 기계

/// 감시의 상태. 입출력 없이 시각과 결과만 받는다.
///
///     idle ──요청 감지──▶ detected(runAt) ──runAt 지남──▶ running ──성공──▶ idle (대기가 남았으면 detected)
///       │                     │                            └──실패──▶ failed(retryAt) ──retryAt 지남──▶ running
///       └──전체 브리핑 차례───┴──────────────────▶ running(full)
///
/// `runAt`은 마지막 실행이 끝난 시각 + 대기 시간이고, 실행한 적이 없으면 지금이다. 실행 중이나 실패
/// 상태에서 들어온 요청은 `pending`에 쌓여 다음 실행이 함께 가져간다. 바로 실행할 요청(장애로 판정된
/// 요청, `runNow`)은 대기 시간을 건너뛴다. 실행 중에 들어왔으면 그 실행이 끝나자마자 실행한다
/// (`runsRightAfter`). 전체 브리핑은 하루 전체를 읽으므로
/// 시작할 때 대기 중인 요청을 함께 가져가고, 성공하면 그 요청은 처리한 것이 된다.
public struct WatchMachine: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case idle
        case detected(runAt: Date)
        case running(startedAt: Date, kind: Briefing.Kind)
        case failed(RunFailure, retryAt: Date)

        public var name: String {
            switch self {
            case .idle: "idle"
            case .detected: "detected"
            case .running: "running"
            case .failed: "failed"
            }
        }
    }

    public private(set) var phase: Phase = .idle
    /// 다음 실행을 기다리는 요청.
    public private(set) var pending: Set<ItemRef> = []
    /// 지금 실행 중인 요청.
    public private(set) var inFlight: Set<ItemRef> = []
    /// 마지막 실행이 끝난 시각. 성공과 실패 모두.
    public private(set) var lastRunEnd: Date?
    /// 실행 중에 바로 실행할 요청이 들어왔다. 실행이 끝나면 대기 시간 없이 바로 실행한다.
    public private(set) var runsRightAfter = false

    public init() {}

    public var isRunning: Bool {
        if case .running = phase { true } else { false }
    }

    /// 실행 중인 브리핑의 종류. 실행 중이 아니면 nil.
    public var runningKind: Briefing.Kind? {
        if case .running(_, let kind) = phase { kind } else { nil }
    }

    /// 대기 중인 요청을 실행할 시각.
    public var runAt: Date? {
        switch phase {
        case .detected(let runAt): runAt
        case .failed(_, let retryAt): retryAt
        case .idle, .running: nil
        }
    }

    /// 새로 트리거된 요청을 대기 목록에 넣고, 실제로 늘어난 수를 돌려준다. 새로 넣은 요청 가운데
    /// `runNow`가 있으면 대기 시간을 건너뛴다. 실행 중이면 그 실행이 끝난 뒤 바로 실행한다.
    mutating func detect(_ refs: [ItemRef], now: Date, cooldown: TimeInterval, runNow: Set<ItemRef> = []) -> Int {
        let added = Set(refs).subtracting(pending).subtracting(inFlight)
        guard !added.isEmpty else { return 0 }
        pending.formUnion(added)
        if case .idle = phase {
            phase = .detected(runAt: nextRun(now: now, cooldown: cooldown))
        }
        if !added.isDisjoint(with: runNow) {
            if isRunning { runsRightAfter = true } else { skipCooldown(now: now) }
        }
        return added.count
    }

    func isDue(now: Date) -> Bool {
        guard !pending.isEmpty, let runAt else { return false }
        return now >= runAt
    }

    /// 대기 시간을 건너뛴다. "지금 확인"이 쓴다.
    mutating func skipCooldown(now: Date) {
        switch phase {
        case .detected: phase = .detected(runAt: now)
        case .failed(let failure, _): phase = .failed(failure, retryAt: now)
        case .idle, .running: break
        }
    }

    /// 대기 중인 요청을 모두 실행으로 옮긴다. 전체 브리핑도 대기 중인 요청을 함께 가져간다.
    mutating func start(now: Date, kind: Briefing.Kind = .realtime) -> Set<ItemRef> {
        inFlight = pending
        pending = []
        phase = .running(startedAt: now, kind: kind)
        return inFlight
    }

    /// 다른 실행이 이미 판단한 요청을 대기 목록에서 뺀다.
    mutating func forget(_ refs: Set<ItemRef>) {
        pending.subtract(refs)
    }

    mutating func succeed(now: Date, cooldown: TimeInterval) {
        inFlight = []
        lastRunEnd = now
        phase = pending.isEmpty ? .idle : .detected(runAt: nextRunAfterFinishing(now: now, cooldown: cooldown))
    }

    /// 실행한 요청을 대기 목록으로 되돌리고 대기 시간 뒤에 다시 실행한다. 실행 중에 바로 실행할 요청이
    /// 들어왔으면 그 요청과 함께 바로 다시 실행한다.
    mutating func fail(_ failure: RunFailure, now: Date, cooldown: TimeInterval) {
        pending.formUnion(inFlight)
        inFlight = []
        lastRunEnd = now
        phase = .failed(failure, retryAt: nextRunAfterFinishing(now: now, cooldown: cooldown))
    }

    /// 실행이 끝난 뒤의 다음 실행 시각. 실행 중에 바로 실행할 요청이 들어왔으면 지금이고, 아니면 대기
    /// 시간 뒤다. 표시는 여기서 내린다.
    private mutating func nextRunAfterFinishing(now: Date, cooldown: TimeInterval) -> Date {
        defer { runsRightAfter = false }
        return runsRightAfter ? now : now + cooldown
    }

    /// 실행이 취소됐다(앱 종료). 요청을 되돌리지만 실패로 세지 않는다.
    mutating func cancel(now: Date, cooldown: TimeInterval) {
        pending.formUnion(inFlight)
        inFlight = []
        phase = pending.isEmpty ? .idle : .detected(runAt: nextRun(now: now, cooldown: cooldown))
        runsRightAfter = false
    }

    /// 꺼졌다. 대기 중인 요청을 버린다. 실행 중인 요청은 끝까지 간다.
    mutating func clearPending() {
        pending = []
        runsRightAfter = false
        if !isRunning { phase = .idle }
    }

    private func nextRun(now: Date, cooldown: TimeInterval) -> Date {
        max(now, (lastRunEnd ?? .distantPast) + cooldown)
    }
}

// MARK: - 감시기

/// 상태 기계에 두레이 확인, AI 실행, 기록 저장, 커서 저장을 붙인 것. 앱의 heartbeat가 `tick`을
/// 부른다.
///
/// 커서는 두 벌이다. `live`는 어디까지 읽었는지(메모리), `saved`는 어디까지 처리했는지(파일)다.
/// 대기 중인 요청이 없으면 둘이 같다. 요청이 걸린 동안 `saved`는 그 앞에 머물러, 앱이 실행 전에
/// 꺼져도 다시 켜면 같은 범위를 다시 읽는다. 실행이 성공하면 실행이 읽은 범위까지 `saved`를 옮긴다.
/// 전체 브리핑은 커서와 관계없이 하루 전체를 읽고, 성공하면 그 범위를 두 커서에 더한다.
@MainActor
public final class Watcher {
    public private(set) var machine = WatchMachine()
    /// 오늘 전체 브리핑의 일정.
    public private(set) var fullSchedule = FullSchedule()
    /// 파일에 있는 커서. 처리한 범위.
    public private(set) var saved: BriefingCursor
    /// 읽은 범위.
    public private(set) var live: BriefingCursor
    /// 지금 실행 중인 브리핑이 읽는 버퍼의 크기. 콘솔이 보여 준다.
    public var bufferCounts: (messages: Int, tasks: Int) { (buffer.messageCount, buffer.taskCount) }
    /// 마지막 업무 확인 시각. 실패한 확인도 센다. 커서의 `taskCheckedAt`과 달리 다음 확인 시각만 정한다.
    public private(set) var taskPolledAt: Date?
    /// 메일을 읽는 길. 메일 계정이 없거나 꺼져 있으면 nil이고, 그러면 실시간 감시할 곳에 메일이 있어도
    /// 읽지 않는다. 앱이 메일 설정이 바뀔 때마다 바꾼다.
    public var mailSource: (any MailSource)?
    /// 마지막 메일 확인 시각. 업무와 같은 주기로 확인한다.
    public private(set) var mailPolledAt: Date?

    /// 감시기가 보내는 일. 앱이 상태와 알림으로 바꾼다.
    public var onEvent: (WatchEvent) -> Void = { _ in }

    private var buffer = WatchBuffer()
    /// 오늘 실행이 성공한 요청. 알리지 않은 요청도 들어 있어, 업무 커서를 옮기지 못해 다시 읽어도
    /// 같은 요청으로 다시 실행하지 않는다. 전체 브리핑이 읽은 항목 가운데 규칙에 걸리는 것도 넣는다.
    private var handled: (day: LocalDay?, refs: Set<ItemRef>) = (nil, [])
    /// 오늘 기록에서 마지막 전체 브리핑을 찾아 일정에 알린 날.
    private var fullLoadedDay: LocalDay?
    private var myName: String?
    private var sourcesID: ObjectIdentifier?
    private var gate: Gate = .off
    private var config: WatchConfig?
    private var isStepping = false
    private var runTask: Task<Void, Never>?
    /// 만드는 중인 브리핑의 단계. 수집을 시작할 때 만들고 실행이 끝나면 비운다.
    private var progress: RunProgress?

    private let runner: any BriefingRunning
    private let store: BriefingStore
    /// 판단 맥락을 읽고, 전체 브리핑의 제안을 보태는 메모리. 없으면 빈 맥락으로 실행하고 보태지 않는다.
    private let memory: MemoryStore?
    /// 메신저 메시지의 Jev 판정기. 없거나 실시간 설정의 Jev 판정이 꺼져 있으면 트리거 규칙만 쓴다.
    private let judge: (any TriggerJudging)?
    /// 확인 요청의 소속을 Jev에 묻는 길. 판정기와 같은 Jev 연결이며, 실시간 설정의 Jev 판정이 켜져
    /// 있을 때만 쓴다.
    private let teamGuesser: (any TeamGuessing)?
    private let cursorFile: BriefingCursorFile
    private let timeZone: TimeZone
    private let clock: () -> Date
    private let log = Logger(subsystem: "ToDooray", category: "watch")

    private enum Gate: Equatable {
        case off, outsideHours
        /// 업무 시간. `realtime`은 실시간 감시가 켜져 있는지.
        case on(realtime: Bool)
    }

    /// 실행 하나가 끝난 뒤에 할 일을 정하는 값.
    private enum Job {
        case realtime
        /// `read`는 전체 브리핑이 읽은 범위, `triggered`는 그 가운데 규칙에 걸리는 항목이다.
        /// `mailUnavailable`은 메일을 읽지 못했을 때 확인 범위에 적을 이유다.
        case full(slot: Date?, read: BriefingCursor, triggered: Set<ItemRef>, mailUnavailable: String?)
    }

    public init(
        runner: any BriefingRunning, store: BriefingStore, cursorFile: BriefingCursorFile, memory: MemoryStore? = nil,
        judge: (any TriggerJudging)? = nil, teamGuesser: (any TeamGuessing)? = nil,
        timeZone: TimeZone = .current, clock: @escaping () -> Date
    ) {
        self.runner = runner
        self.store = store
        self.memory = memory
        self.judge = judge
        self.teamGuesser = teamGuesser
        self.cursorFile = cursorFile
        self.timeZone = timeZone
        self.clock = clock
        let cursor = cursorFile.load()
        saved = cursor
        live = cursor
    }

    public var isRunning: Bool { runTask != nil }

    /// heartbeat 한 번. 앞선 틱이 아직 확인 중이면 건너뛴다.
    public func tick(config: WatchConfig, sources: any WatchSources) async {
        guard !isStepping else { return }
        isStepping = true
        defer { isStepping = false }
        await step(config: config, sources: sources, now: false)
    }

    /// "지금 확인": 업무 확인 주기와 대기 시간을 건너뛰고 지금 확인해서, 대기 중인 요청이 있으면
    /// 바로 실행한다. 실행 중이면 그 실행이 끝난 뒤 대기 시간을 기다린다. 받아들였으면 true.
    @discardableResult
    public func runNow(config: WatchConfig, sources: any WatchSources) async -> Bool {
        guard !isStepping, runTask == nil, canRunNow(config: config) else { return false }
        isStepping = true
        defer { isStepping = false }
        await step(config: config, sources: sources, now: true)
        return true
    }

    /// "지금 확인"을 누를 수 있는지.
    public func canRunNow(config: WatchConfig) -> Bool {
        config.isOn && config.settings.workHours.isWorkTime(clock(), in: timeZone) && runTask == nil
    }

    /// "지금 브리핑": 일정과 관계없이 지금 오늘 전체 브리핑을 시작한다. 하루 전체를 모아 실행을
    /// 시작했으면 true. 실행 중이거나 수집이 실패했으면 false.
    @discardableResult
    public func runFullNow(config: WatchConfig, sources: any WatchSources) async -> Bool {
        guard !isStepping, canRunFullNow(config: config) else { return false }
        isStepping = true
        defer { isStepping = false }
        self.config = config
        adopt(sources)
        await startFull(slot: nil, config: config, sources: sources, now: clock())
        return runTask != nil
    }

    /// "지금 브리핑"을 누를 수 있는지. 사람이 직접 누르는 것이므로 업무 시간 밖에도 실행한다.
    public func canRunFullNow(config: WatchConfig) -> Bool {
        config.fullOn && runTask == nil
    }

    /// 오늘 남은 다음 전체 브리핑 시각. 꺼져 있거나 남은 것이 없으면 nil.
    public func nextFullRun(config: WatchConfig) -> Date? {
        guard config.fullOn else { return nil }
        return fullSchedule.nextRun(after: clock(), settings: config.settings, in: timeZone)
    }

    /// 실행 중인 브리핑이 끝날 때까지 기다린다. 끝나자마자 이어서 시작한 실행(장애)도 기다린다. 콘솔과
    /// 테스트가 쓴다.
    public func waitForRun() async {
        while let task = runTask {
            await task.value
            if runTask == task { return }
        }
    }

    // MARK: 틱

    private func step(config: WatchConfig, sources: any WatchSources, now force: Bool) async {
        self.config = config
        let now = clock()
        adopt(sources)
        fullSchedule.observe(settings: config.settings, isOn: config.fullOn, now: now, in: timeZone)

        guard config.isAwake else {
            if gate != .off {
                pause()
                gate = .off
                onEvent(.turnedOff)
            }
            return
        }
        let hours = config.settings.workHours
        guard hours.isWorkTime(now, in: timeZone) else {
            if gate != .outsideHours {
                gate = .outsideHours
                onEvent(.outsideHours(nextStart: hours.nextStart(after: now, in: timeZone)))
            }
            return
        }
        let previousGate = gate
        gate = .on(realtime: config.isOn)
        if !config.isOn, previousGate != gate {
            // 실시간 감시만 껐으면 대기 중인 요청을 버리고 다음 전체 브리핑을 기다린다.
            if previousGate == .on(realtime: true) { pause() }
            onEvent(.waitingForFull)
        }

        // 전체 브리핑이 대기 중인 실시간 요청보다 먼저다. 실행 중인 브리핑이 있으면 끝난 뒤의 틱에 시작한다.
        if config.fullOn, runTask == nil {
            await loadLastFullRun(now: now)
            if let slot = fullSchedule.dueSlot(now: now, settings: config.settings, in: timeZone) {
                await startFull(slot: slot, config: config, sources: sources, now: now)
                return
            }
        }
        guard config.isOn else { return }

        let realtime = config.settings.realtime
        let cooldown = TimeInterval(realtime.cooldownMinutes * 60)
        var found: [ItemRef] = []
        var newMessages: [ChatMessage] = []
        var polled = false
        do throws(DoorayError) {
            if myName == nil { myName = try await sources.myName() }
            if realtime.sources.contains(.chat) {
                newMessages = try await pollChat(sources, now: now)
                polled = true
            }
            if realtime.sources.contains(.task), force || isTaskPollDue(now: now, every: realtime.taskPollMinutes) {
                found += try await pollTasks(sources, now: now)
                polled = true
            }
        } catch .unauthorized {
            onEvent(.doorayUnauthorized(pending: machine.pending.count))
            return
        } catch .cancelled {
            return
        } catch {
            // 네트워크, 429, 서버 오류. 상태를 바꾸지 않고 다음 틱에 다시 읽는다. 읽은 만큼은 아래에서 판단한다.
            log.error("watch poll failed: \(String(describing: error), privacy: .public)")
        }
        if realtime.sources.contains(.mail), let mailSource, force || isMailPollDue(now: now, every: realtime.taskPollMinutes) {
            found += await pollMail(mailSource, now: now)
            polled = true
        }
        let chat = await chatTriggers(in: newMessages, realtime: realtime, now: now)
        found += chat.triggered

        let added = await addPending(found, runNow: chat.runNow, now: now, cooldown: cooldown)
        settleIfQuiet(now: now)
        if machine.pending.isEmpty, !machine.isRunning {
            if polled { onEvent(.checked(at: now)) }
        } else if added > 0, let runAt = machine.runAt {
            onEvent(.detected(count: machine.pending.count, runAt: runAt))
        }

        if force { machine.skipCooldown(now: now) }
        if runTask == nil, machine.isDue(now: now) {
            await startRun(config: config, now: now)
        }
    }

    /// 다른 Dooray 계정으로 바뀌었으면 메모리의 진행을 버리고 저장된 커서부터 다시 읽는다.
    private func adopt(_ sources: any WatchSources) {
        let id = ObjectIdentifier(sources)
        guard id != sourcesID else { return }
        if sourcesID != nil { pause() }
        sourcesID = id
        myName = nil
    }

    /// 대기 중인 요청과 읽은 범위를 버린다. 다시 켜면 저장된 커서부터 다시 읽어 같은 요청을 찾는다.
    private func pause() {
        machine.clearPending()
        buffer = WatchBuffer()
        live = saved
        taskPolledAt = nil
        mailPolledAt = nil
    }

    // MARK: 확인

    /// 방 목록을 읽고 지난 확인 뒤에 바뀐 방만 읽어, 새 메시지를 돌려준다. 처음이면 모든 방의 기준
    /// 시각만 잡는다.
    private func pollChat(_ sources: any WatchSources, now: Date) async throws(DoorayError) -> [ChatMessage] {
        let defaultSince = live.chatCheckedAt ?? now
        let scan = try await sources.scanMessenger(since: live.rooms, defaultSince: defaultSince, now: now)
        let read = Self.readRange(of: scan, now: now)
        live.rooms.merge(read.rooms) { _, new in new }
        if let checkedAt = read.chatCheckedAt { live.chatCheckedAt = checkedAt }
        buffer.add(scan)
        return scan.messages
    }

    /// 새 메시지 가운데 트리거할 것(`triggered`)과, 그 가운데 장애로 판정해 바로 실행할 것(`runNow`).
    /// Jev 판정이 켜져 있으면 Jev에 묻고, 꺼져 있거나 그 메시지의 호출이 실패했으면 트리거 규칙으로
    /// 정한다. 트리거 규칙으로 정한 메시지는 바로 실행하지 않는다. 내가 보낸 메시지와 이미 알렸거나
    /// 처리했거나 대기 중인 메시지는 Jev에 묻지 않는다. 물을 질문은 `JevJudgment.route`가 정한다.
    private func chatTriggers(
        in messages: [ChatMessage], realtime: RealtimeSettings, now: Date
    ) async -> (triggered: [ItemRef], runNow: Set<ItemRef>) {
        let name = myName ?? ""
        let byRules = { (message: ChatMessage) in Triggers.isTrigger(message, myName: name) }
        guard realtime.jevEnabled, let judge, !messages.isEmpty else {
            return (messages.filter(byRules).map(\.ref), [])
        }

        let known = await knownRefs(now: now)
        var asked: [(message: ChatMessage, request: JevRequest)] = []
        for message in messages where !known.contains(message.ref) {
            switch JevJudgment.route(for: message, myName: name) {
            case .skip: break
            case .ask(let request): asked.append((message, request))
            }
        }
        guard !asked.isEmpty else { return ([], []) }

        // 실패한 메시지는 트리거 규칙으로 정한다. 실패 이유는 판정기가 로그에 남긴다.
        let results = await judge.judge(asked.map(\.request))
        var triggered: [ItemRef] = []
        var runNow: Set<ItemRef> = []
        for (message, request) in asked {
            switch results[request.ref] {
            case .success(let answers):
                if JevJudgment.isTrigger(answers) { triggered.append(message.ref) }
                if JevJudgment.runsNow(answers) { runNow.insert(message.ref) }
            case .failure, nil:
                if byRules(message) { triggered.append(message.ref) }
            }
        }
        return (triggered, runNow)
    }

    /// 오늘 이미 알렸거나 처리했거나, 대기·실행 중인 요청.
    private func knownRefs(now: Date) async -> Set<ItemRef> {
        let today = LocalDay(containing: now, in: timeZone)
        return await reportedRefs(on: today)
            .union(handledRefs(on: today))
            .union(machine.pending)
            .union(machine.inFlight)
    }

    /// 메신저 확인 한 번이 끝까지 읽은 범위.
    ///
    /// 최신 50개를 넘게 받은 방은 앞부분을 놓쳤지만 다시 읽어도 같다. 놓친 수는 입력의 `gaps`가
    /// 알리고, 커서는 옮긴다. 실패한 방이 있으면 처음 보는 방의 하한(`chatCheckedAt`)을 옮기지 않아,
    /// 그 방을 다음 확인에서 같은 하한부터 읽는다.
    private static func readRange(of scan: MessengerScan, now: Date) -> BriefingCursor {
        var rooms = scan.checked
        for message in scan.messages where scan.checked[message.roomID] == nil {
            rooms[message.roomID] = now
        }
        return BriefingCursor(rooms: rooms, chatCheckedAt: scan.faults == 0 ? now : nil)
    }

    private func isTaskPollDue(now: Date, every minutes: Int) -> Bool {
        guard let taskPolledAt else { return true }
        return now.timeIntervalSince(taskPolledAt) >= TimeInterval(minutes * 60)
    }

    /// 지난 확인 뒤에 바뀐 업무를 읽는다. 처음이면 기준 시각만 잡는다. 다시 읽을 수 있는 실패가
    /// 있으면 커서를 그대로 두어 다음 확인이 같은 하한부터 읽는다.
    private func pollTasks(_ sources: any WatchSources, now: Date) async throws(DoorayError) -> [ItemRef] {
        taskPolledAt = now
        guard let since = live.taskCheckedAt else {
            live.taskCheckedAt = now
            return []
        }
        let scan = try await sources.scanTaskChanges(since: since, now: now)
        if !scan.issues.contains(where: \.isRetried) { live.taskCheckedAt = now }
        buffer.add(scan)
        return Triggers.refs(in: scan, myName: myName ?? "")
    }

    private func isMailPollDue(now: Date, every minutes: Int) -> Bool {
        guard let mailPolledAt else { return true }
        return now.timeIntervalSince(mailPolledAt) >= TimeInterval(minutes * 60)
    }

    /// 메일 서버와 이 Mac의 시계가 조금 달라도 놓치지 않게, 지난 확인보다 이만큼 앞부터 다시 읽는다.
    /// 다시 읽은 메일은 대기 중이거나 오늘 실행한 요청과 겹쳐 다시 실행되지 않는다.
    static let mailOverlap: TimeInterval = 2 * 60

    /// 지난 확인 뒤에 받은 메일을 읽는다. 처음이면 기준 시각만 잡는다. 실패하면 커서를 그대로 두어
    /// 다음 확인이 같은 하한부터 읽는다. 메일 오류는 두레이 상태를 바꾸지 않는다.
    private func pollMail(_ source: any MailSource, now: Date) async -> [ItemRef] {
        mailPolledAt = now
        guard let since = live.mailCheckedAt else {
            live.mailCheckedAt = now
            return []
        }
        do throws(MailError) {
            let scan = try await source.scanMail(since: since.addingTimeInterval(-Self.mailOverlap), now: now)
            live.mailCheckedAt = now
            buffer.add(scan)
            return Triggers.refs(in: scan)
        } catch {
            log.error("mail poll failed: \(error.name, privacy: .public)")
            return []
        }
    }

    /// 이미 알렸거나 오늘 실행한 요청을 빼고 대기 목록에 넣는다. `runNow`는 바로 실행할 요청이다.
    private func addPending(_ found: [ItemRef], runNow: Set<ItemRef>, now: Date, cooldown: TimeInterval) async -> Int {
        guard !found.isEmpty else { return 0 }
        let today = LocalDay(containing: now, in: timeZone)
        let reported = await reportedRefs(on: today)
        let fresh = found.filter { !reported.contains($0) && !handledRefs(on: today).contains($0) }
        return machine.detect(fresh, now: now, cooldown: cooldown, runNow: runNow)
    }

    /// 대기 중인 요청도 실행도 없으면 읽은 범위를 처리한 것으로 친다.
    private func settleIfQuiet(now: Date) {
        guard machine.pending.isEmpty, !machine.isRunning else { return }
        buffer = WatchBuffer()
        save(live, now: now)
    }

    // MARK: 실행

    private func startRun(config: WatchConfig, now: Date) async {
        let settings = config.settings
        let runnerName = settings.realtime.runner
        let today = LocalDay(containing: now, in: timeZone)
        // Codex는 사용자가 연결 탭에서 허용했을 때만 Slack을 읽는다.
        let readsSlack = settings.slack.reads(with: runnerName)
        let reported = await reportedRefs(on: today)
        let slack: SlackCheckpoint? = if readsSlack {
            SlackCheckpoint(
                checkedAt: saved.slackCheckedAt.flatMap { LocalDay(containing: $0, in: timeZone) == today ? $0 : nil },
                reported: Array(reported)
            )
        } else {
            nil
        }

        let context = await workContext(settings)
        let refs = machine.start(now: now)
        let batch = buffer
        buffer = WatchBuffer()
        let readUpTo = live
        let input = BriefingInput(
            kind: .realtime,
            now: now,
            timeZone: timeZone,
            context: context,
            messenger: batch.messengerScan(),
            tasks: batch.taskScan(),
            slack: slack,
            // 대기 목록에는 알리지 않은 요청만 있지만, 함께 모아 둔 항목에는 이미 알린 것이 섞일 수 있다.
            reported: reported,
            mail: batch.mailScan()
        )
        onEvent(.runStarted(count: refs.count, at: now))
        report(.realtime(
            requests: refs.count, runner: runnerName, judgedByJev: settings.realtime.jevEnabled && judge != nil,
            readsSlack: readsSlack, startedAt: now
        ))
        launch(.realtime, input: input, settings: settings, batch: batch, readUpTo: readUpTo)
    }

    /// 오늘 전체 브리핑. 메신저는 오늘 00:00부터 방마다, 업무와 메일은 직전 근무일 퇴근 시각부터 다시
    /// 읽고, 오늘 이미 알린 항목에 표시를 붙여 실행한다. 두레이 수집이 실패하면 실행하지 않고 일정에
    /// 실패로 알린다. 메일은 읽지 못해도 실행하고, 확인 범위에 메일을 읽지 못했다고 적는다.
    private func startFull(slot: Date?, config: WatchConfig, sources: any WatchSources, now: Date) async {
        let settings = config.settings
        let today = LocalDay(containing: now, in: timeZone)
        let previousWorkEnd = settings.workHours.previousWorkEnd(before: now, in: timeZone)
        let runnerName = settings.realtime.runner
        let readsSlack = settings.slack.reads(with: runnerName)
        report(.full(runner: runnerName, readsMail: mailSource != nil, readsSlack: readsSlack, startedAt: now))
        let messenger: MessengerScan
        let tasks: TaskScan
        do throws(DoorayError) {
            if myName == nil { myName = try await sources.myName() }
            messenger = try await sources.scanMessenger(since: [:], defaultSince: today.date(at: Self.midnight, in: timeZone), now: now)
            advance(.messenger, count: messenger.messages.count)
            tasks = try await sources.scanTaskChanges(since: previousWorkEnd, now: now)
            advance(.tasks, count: tasks.tasks.count)
        } catch .unauthorized {
            fullSchedule.fail(slot: slot, now: now)
            onEvent(.doorayUnauthorized(pending: machine.pending.count))
            abandonProgress()
            return
        } catch .cancelled {
            abandonProgress()
            return
        } catch {
            fullSchedule.fail(slot: slot, now: now)
            log.error("full briefing collection failed: \(String(describing: error), privacy: .public)")
            abandonProgress()
            return
        }

        let reported = await reportedRefs(on: today)
        // 전체 브리핑은 Slack도 오늘 00:00부터 읽고, 이미 알린 Slack 항목은 빼지 않고 표시만 한다.
        let slack: SlackCheckpoint? = readsSlack
            ? SlackCheckpoint(checkedAt: nil, reported: Array(reported))
            : nil
        var read = Self.readRange(of: messenger, now: now)
        if !tasks.issues.contains(where: \.isRetried) { read.taskCheckedAt = now }
        let name = myName ?? ""
        var triggered = Set(Triggers.refs(in: messenger, myName: name) + Triggers.refs(in: tasks, myName: name))

        // 메일 계정이 없거나 브리핑에 넣지 않았으면 메일 없이 실행한다.
        var mail: MailScan?
        var mailUnavailable: String?
        if let mailSource {
            do throws(MailError) {
                let scan = try await mailSource.scanMail(since: previousWorkEnd, now: now)
                advance(.mail, count: scan.messages.count)
                mail = scan
                read.mailCheckedAt = now
                triggered.formUnion(Triggers.refs(in: scan))
            } catch {
                // 메일 오류는 두레이 수집과 일정을 바꾸지 않는다. 메일 커서도 그대로 둔다.
                log.error("full briefing mail scan failed: \(error.name, privacy: .public)")
                mailUnavailable = error.unavailableReason
                advance(.mail, count: nil)
            }
        }

        let context = await workContext(settings)
        let covered = machine.start(now: now, kind: .full)
        let batch = buffer
        buffer = WatchBuffer()
        let readUpTo = live
        let input = BriefingInput(
            kind: .full,
            now: now,
            timeZone: timeZone,
            context: context,
            messenger: messenger,
            tasks: tasks,
            slack: slack,
            reported: reported,
            mail: mail
        )
        log.info("full briefing started with \(covered.count, privacy: .public) pending requests covered")
        onEvent(.fullStarted(at: now, slot: slot))
        launch(.full(slot: slot, read: read, triggered: triggered, mailUnavailable: mailUnavailable), input: input, settings: settings, batch: batch, readUpTo: readUpTo)
    }

    private static let midnight = ClockTime(hour: 0, minute: 0)!

    /// 메모리로 만든 판단 맥락. 메모리를 읽지 못하면 내 이름만 넣고 실행한다.
    private func workContext(_ settings: BriefingSettings) async -> WorkContext {
        var loaded = Memory()
        if let memory {
            do throws(MemoryError) {
                loaded = try await memory.load()
            } catch {
                log.error("cannot read the briefing memory: \(error.message, privacy: .public)")
            }
        }
        return WorkContext(memory: loaded, myName: myName ?? "", slackWorkspace: settings.slack.workspace)
    }

    /// 전체 브리핑의 메모리 제안을 규칙대로 보태고, 확인 범위에 적을 결과를 돌려준다. 보탠 것도 물은
    /// 것도 없으면 nil이다. 보태지 못해도 브리핑은 그대로 낸다.
    private func learn(_ suggestion: MemorySuggestion?) async -> MemoryNote? {
        guard let memory, let suggestion else { return nil }
        switch suggestion {
        case .unreadable:
            return MemoryNote(refused: "제안의 모양이 다릅니다.")
        case .proposal(let proposal):
            guard !proposal.isEmpty else { return nil }
            do throws(MemoryError) {
                let note = MemoryNote(try await memory.learn(proposal, myName: myName, now: clock()))
                return note.learned.isEmpty && note.asked.isEmpty ? nil : note
            } catch {
                log.error("memory proposal refused: \(error.message, privacy: .public)")
                return MemoryNote(refused: error.message)
            }
        }
    }

    /// 소속을 묻는 확인 요청 가운데 AI가 추정하지 못한 사람을 Jev에 묻고, 기준을 넘은 팀을 추정으로
    /// 보탠다. Jev 판정이 꺼져 있거나 호출이 실패하면 아무것도 하지 않는다. 브리핑은 그대로 낸다.
    private func guessTeams(from input: BriefingInput) async {
        guard config?.settings.realtime.jevEnabled == true, let teamGuesser, let memory else { return }
        let requests: [TeamGuessRequest]
        do throws(MemoryError) {
            requests = TeamGuessRule.requests(memory: try await memory.load(), input: input, myName: myName)
        } catch {
            log.error("cannot read the briefing memory: \(error.message, privacy: .public)")
            return
        }
        guard !requests.isEmpty else { return }
        let results = await teamGuesser.guessTeams(requests)
        for request in requests {
            guard case .success(let answer)? = results[request.person], let team = TeamGuessRule.team(from: answer) else { continue }
            let topic = MemoryTopic(kind: .person, name: request.person)
            let source = TeamGuessRule.source(of: request)
            do throws(MemoryError) {
                _ = try await memory.update { $0.offerGuess(topic, field: .team, value: team, source: source) }
            } catch {
                log.error("cannot save a team guess: \(error.message, privacy: .public)")
            }
        }
    }

    /// 실행기를 백그라운드에서 돌리고, 끝나면 `finish`로 결과를 처리한다.
    private func launch(_ job: Job, input: BriefingInput, settings: BriefingSettings, batch: WatchBuffer, readUpTo: BriefingCursor) {
        let runnerName = settings.realtime.runner
        let choice = ModelChoice(model: settings.realtime.model[runnerName], effort: settings.realtime.effort[runnerName])
        let runner = self.runner
        let progressID = progress?.id
        let onActivity: @Sendable (RunnerActivity) -> Void = { [weak self] activity in
            Task { @MainActor in self?.apply(activity, toRun: progressID) }
        }
        runTask = Task { [weak self] in
            let result = await runner.run(kind: .named(runnerName), input: input, settings: choice, onActivity: onActivity)
            // 실행 중에 바로 실행할 요청이 들어왔는지는 `finish`가 표시를 내리기 전에 읽는다.
            let runsRightAfter = self?.machine.runsRightAfter ?? false
            await self?.finish(result, job: job, batch: batch, readUpTo: readUpTo, input: input, runner: runnerName, choice: choice)
            // 취소(앱 종료)는 다시 실행하지 않는다.
            if runsRightAfter, !result.isCancelled {
                await self?.runRightAfterIfDue()
            }
        }
    }

    // MARK: 진행

    /// 새 실행의 진행을 알린다.
    private func report(_ started: RunProgress) {
        progress = started
        onEvent(.progress(started))
    }

    /// 수집 단계 하나를 마쳤다.
    private func advance(_ step: RunProgress.Step, count: Int?) {
        guard var current = progress else { return }
        current.complete(step, count: count)
        progress = current
        onEvent(.progress(current))
    }

    /// 실행기가 알린 진행. 이미 끝났거나 다른 실행의 것이면 버린다. 꺼진 동안에는 알리지 않는다.
    private func apply(_ activity: RunnerActivity, toRun id: UUID?) {
        guard var current = progress, current.id == id, current.apply(activity) else { return }
        progress = current
        if config?.isAwake ?? false { onEvent(.progress(current)) }
    }

    /// 수집이 실패해 실행하지 않는다.
    private func abandonProgress() {
        guard progress != nil else { return }
        progress = nil
        onEvent(.runAbandoned)
    }

    /// 실행 중에 바로 실행할 요청(장애)이 들어왔으면, 실행이 끝나자마자 다음 틱을 기다리지 않고 시작한다.
    /// 틱이 확인 중이면 그 틱이 시작하게 둔다. 마지막 틱의 설정을 쓰고, 꺼졌거나 업무 시간 밖이거나
    /// 전체 브리핑 차례이면 시작하지 않고 다음 틱에 맡긴다. 전체 브리핑은 대기 중인 요청을 함께 가져간다.
    private func runRightAfterIfDue() async {
        let now = clock()
        guard runTask == nil, !isStepping, let config, config.isOn,
              config.settings.workHours.isWorkTime(now, in: timeZone),
              machine.isDue(now: now)
        else { return }
        if config.fullOn, fullSchedule.dueSlot(now: now, settings: config.settings, in: timeZone) != nil { return }
        isStepping = true
        defer { isStepping = false }
        await startRun(config: config, now: now)
    }

    private func finish(
        _ result: Result<RunReport, RunFailure>, job: Job, batch: WatchBuffer, readUpTo: BriefingCursor,
        input: BriefingInput, runner: RunnerName, choice: ModelChoice
    ) async {
        let now = clock()
        let cooldown = TimeInterval((config?.settings.realtime.cooldownMinutes ?? 5) * 60)
        // 실행 중에 꺼졌으면 결과는 저장하지만 알리지 않는다.
        let isOn = config?.isAwake ?? false
        progress = nil
        defer { runTask = nil }

        switch result {
        case .success(let report):
            // 기록 시각은 앱 시계를 따른다. 디버그 콘솔이 멈춘 시계도 같은 날짜 파일에 들어간다.
            var briefing = report.briefing.recorded(at: now)
            if case .full(_, _, _, let reason?) = job {
                briefing = briefing.marking(.mail, unavailable: reason)
            }
            // 메모리는 전체 브리핑만 보탠다. 실시간 브리핑의 답에는 제안이 없다(`RunReport.memory`).
            if case .full = job, let note = await learn(report.memory) {
                briefing = briefing.with(coverage: briefing.coverage.with(memory: note))
            }
            if case .full = job { await guessTeams(from: input) }
            do throws(BriefingStoreError) {
                try await store.append(briefing)
            } catch {
                log.error("cannot store a briefing: \(String(describing: error), privacy: .public)")
            }
            var done = machine.inFlight.union(briefing.todos.flatMap(\.refs))
            var readUpTo = readUpTo
            if case .full(_, let read, let triggered, _) = job {
                // 전체 브리핑이 읽은 범위는 처리한 것이다. 바로 뒤의 실시간 확인이 다시 읽지 않는다.
                done.formUnion(triggered)
                live = live.merging(read)
                readUpTo = readUpTo.merging(read)
                fullSchedule.succeed(at: now)
                // 전체 브리핑이 도는 동안 실시간 확인이 같은 항목을 다시 읽어 대기 목록에 넣었을 수 있다.
                machine.forget(done)
            }
            markHandled(done, now: now)

            machine.succeed(now: now, cooldown: cooldown)
            if input.slack != nil, briefing.coverage.unavailable[.slack] == nil {
                live.slackCheckedAt = input.now
            }
            if machine.pending.isEmpty {
                buffer = WatchBuffer()
                save(live, now: now)
            } else {
                readUpTo.slackCheckedAt = live.slackCheckedAt
                save(readUpTo, now: now)
            }
            guard isOn else { return }
            onEvent(.delivered(briefing))
            if report.usedRunnerDefault { onEvent(.modelFellBack(choice)) }
            if let runAt = machine.runAt { onEvent(.detected(count: machine.pending.count, runAt: runAt)) }

        case .failure(.cancelled):
            buffer = batch.merged(with: buffer)
            machine.cancel(now: now, cooldown: cooldown)

        case .failure(let failure):
            buffer = batch.merged(with: buffer)
            machine.fail(failure, now: now, cooldown: cooldown)
            if case .full(let slot, _, _, _) = job { fullSchedule.fail(slot: slot, now: now) }
            guard isOn else { return }
            onEvent(.runFailed(failure, runner: runner, pending: machine.pending.count))
        }
    }

    /// 오늘 실행이 판단한 요청. 날이 바뀌면 비운다.
    private func handledRefs(on day: LocalDay) -> Set<ItemRef> {
        handled.day == day ? handled.refs : []
    }

    private func markHandled(_ refs: Set<ItemRef>, now: Date) {
        let today = LocalDay(containing: now, in: timeZone)
        if handled.day != today { handled = (today, []) }
        handled.refs.formUnion(refs)
    }

    /// 앱을 켠 뒤 그날 처음 일정을 볼 때, 오늘 기록의 마지막 전체 브리핑을 일정에 알린다. 그래야
    /// 앱을 다시 켜도 이미 돈 슬롯을 다시 돌리지 않는다.
    private func loadLastFullRun(now: Date) async {
        let today = LocalDay(containing: now, in: timeZone)
        guard fullLoadedDay != today else { return }
        fullLoadedDay = today
        do throws(BriefingStoreError) {
            let record = try await store.record(for: today)
            if let last = record.briefings.last(where: { $0.kind == .full }) {
                fullSchedule.remember(lastRunAt: last.createdAt)
            }
        } catch {
            log.error("cannot read today's briefings: \(String(describing: error), privacy: .public)")
        }
    }

    // MARK: 저장

    private func reportedRefs(on day: LocalDay) async -> Set<ItemRef> {
        do throws(BriefingStoreError) {
            return try await store.reportedRefs(on: day)
        } catch {
            log.error("cannot read reported items: \(String(describing: error), privacy: .public)")
            return []
        }
    }

    private func save(_ cursor: BriefingCursor, now: Date) {
        let trimmed = cursor.forgettingOldRooms(now: now)
        guard trimmed != saved else { return }
        saved = trimmed
        do {
            try cursorFile.save(trimmed)
        } catch {
            log.error("cannot save the watch cursor: \(String(describing: error), privacy: .public)")
        }
    }
}

extension Result<RunReport, RunFailure> {
    /// 실행이 취소됐다(앱 종료).
    var isCancelled: Bool {
        if case .failure(.cancelled) = self { true } else { false }
    }
}

extension ChatMessage {
    /// 이 메시지를 가리키는 항목.
    var ref: ItemRef { .chat(roomID: roomID, messageID: id) }
}

extension Briefing {
    /// 같은 브리핑을 `date`에 만든 것으로.
    func recorded(at date: Date) -> Briefing {
        Briefing(id: id, kind: kind, createdAt: date, runner: runner, todos: todos, handled: handled, digests: digests, coverage: coverage)
    }

    /// 같은 브리핑의 확인 범위에 `source`를 읽지 못했다고 적은 것.
    func marking(_ source: Source, unavailable reason: String) -> Briefing {
        var unavailable = coverage.unavailable
        unavailable[source] = reason
        let marked = Coverage(
            checked: coverage.checked, unavailable: unavailable, partial: coverage.partial,
            excluded: coverage.excluded, memory: coverage.memory
        )
        return with(coverage: marked)
    }

    /// 같은 브리핑의 확인 범위를 바꾼 것.
    func with(coverage: Coverage) -> Briefing {
        Briefing(id: id, kind: kind, createdAt: createdAt, runner: runner, todos: todos, handled: handled, digests: digests, coverage: coverage)
    }
}

extension MailError {
    /// 브리핑의 확인 범위에 보일 한국어 이유.
    var unavailableReason: String {
        switch self {
        case .authFailed: "메일 서버가 로그인을 받지 않음"
        case .unreachable: "메일 서버에 연결하지 못함"
        case .timedOut: "메일 서버가 응답하지 않음"
        case .refused, .malformed, .staleUIDValidity, .cancelled: "메일을 읽지 못함"
        }
    }
}

extension WorkHours {
    /// `date` 뒤의 가장 가까운 업무 시작 시각.
    public func nextStart(after date: Date, in timeZone: TimeZone) -> Date? {
        let today = LocalDay(containing: date, in: timeZone)
        for ahead in 0...7 {
            if let window = window(on: today.adding(days: ahead), in: timeZone), window.lowerBound > date {
                return window.lowerBound
            }
        }
        return nil
    }
}
