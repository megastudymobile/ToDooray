// Author: JunyoungJung · 2026-12-02
import DooraySync
import Foundation
import Testing
@testable import Briefing

// 감시기를 가짜 Dooray, 가짜 실행기, 실제 기록 저장소, 가짜 시계로 돌린다. 2026-12-02는 수요일이고
// 기본 업무 시간은 09:30–18:30이다.

/// 메시지와 업무를 시각과 함께 쌓아 두고, 실제 수집처럼 하한과 상한 사이의 것만 돌려주는 Dooray.
actor FakeDooray: WatchSources {
    private var rooms: [String: (kind: ChatMessage.RoomKind, messages: [ChatMessage])] = [:]
    private var tasks: [TaskChange] = []
    private(set) var messengerCalls: [(since: [String: Date], defaultSince: Date, now: Date)] = []
    private(set) var taskCalls: [Date] = []
    private var nextError: DoorayError?

    func openRoom(_ id: String, kind: ChatMessage.RoomKind = .direct) {
        if rooms[id] == nil { rooms[id] = (kind, []) }
    }

    /// `from`이 nil이면 내가 보낸 메시지다.
    func send(_ id: String, in room: String, at time: String, from sender: String? = "이동료", text: String = "자료 부탁해요") {
        openRoom(room)
        let kind = rooms[room]!.kind
        rooms[room]!.messages.append(ChatMessage(
            roomID: room, id: id, sentAt: at(time), roomKind: kind, roomTitle: "",
            sender: .member(name: sender ?? "김담당", isMe: sender == nil), text: text
        ))
    }

    /// 봇이 보낸 메시지.
    func sendFromBot(_ id: String, in room: String, at time: String, text: String) {
        openRoom(room)
        let kind = rooms[room]!.kind
        rooms[room]!.messages.append(ChatMessage(
            roomID: room, id: id, sentAt: at(time), roomKind: kind, roomTitle: "", sender: .bot, text: text
        ))
    }

    func assign(_ id: String, at time: String) {
        tasks.append(TaskChange(
            id: id, projectID: "3001", projectCode: "FE", number: Int(id) ?? 1, subject: "로그인 오류 수정",
            roles: [.assignee], authorName: "박팀장", isNew: true, updatedAt: at(time), dueDate: nil,
            workflowName: "할 일", closed: false, body: "재현 경로를 확인해 주세요", comments: []
        ))
    }

    func failNextScan(with error: DoorayError) {
        nextError = error
    }

    func scanMessenger(since: [String: Date], defaultSince: Date, now: Date) async throws(DoorayError) -> MessengerScan {
        messengerCalls.append((since, defaultSince, now))
        if let error = nextError {
            nextError = nil
            throw error
        }
        var messages: [ChatMessage] = []
        var checked: [String: Date] = [:]
        for (id, room) in rooms {
            let lower = since[id] ?? defaultSince
            messages += room.messages.filter { lower <= $0.sentAt && $0.sentAt <= now }
            checked[id] = now
        }
        return MessengerScan(messages: messages, checked: checked, roomCount: rooms.count, faults: 0, gaps: 0, unidentified: 0)
    }

    func scanTaskChanges(since: Date, now: Date) async throws(DoorayError) -> TaskScan {
        taskCalls.append(since)
        let changed = tasks.filter { since <= $0.updatedAt && $0.updatedAt <= now }
        return TaskScan(tasks: changed, others: [], projectCount: 1, issues: [], since: since, checkedAt: now)
    }

    func myName() async throws(DoorayError) -> String { "김담당" }
}

/// 입력의 메신저 메시지, 새 업무, 메일을 하나씩 할 일로 고르는 실행기. 브리핑 종류는 입력을 따른다.
/// 실패를 차례로 지정하거나 실행을 붙잡아 둘 수 있다.
actor FakeRunner: BriefingRunning {
    private(set) var inputs: [BriefingInput] = []
    private var failures: [RunFailure] = []
    private var holds = false
    private var held: CheckedContinuation<Void, Never>?
    /// 실행마다 답에 담는 메모리 제안. 실제 실행기는 전체 브리핑에만 담지만, 감시기가 실시간 브리핑의
    /// 제안을 무시하는지 보려고 종류와 관계없이 담는다.
    private var memory: MemorySuggestion?
    /// 켜면 입력과 관계없이 할 일이 없는 브리핑을 낸다.
    private var reportsNothing = false
    /// 실행마다 붙잡기 전에 알리는 진행.
    private var activities: [RunnerActivity] = []

    func announce(_ activities: [RunnerActivity]) {
        self.activities = activities
    }

    func reportNothing() {
        reportsNothing = true
    }

    func propose(_ memory: MemorySuggestion?) {
        self.memory = memory
    }

    func failNext(_ failure: RunFailure) {
        failures.append(failure)
    }

    func hold() {
        holds = true
    }

    func release() {
        holds = false
        held?.resume()
        held = nil
    }

    var isHolding: Bool { held != nil }

    func run(
        kind: RunnerKind, input: BriefingInput, settings: ModelChoice,
        onActivity: @escaping @Sendable (RunnerActivity) -> Void
    ) async -> Result<RunReport, RunFailure> {
        inputs.append(input)
        activities.forEach(onActivity)
        if holds {
            await withCheckedContinuation { held = $0 }
        }
        if !failures.isEmpty { return .failure(failures.removeFirst()) }
        if reportsNothing {
            let empty = Briefing(kind: input.kind, createdAt: Date(), runner: kind.name, todos: [], coverage: Coverage(checked: [:]))
            return .success(RunReport(briefing: empty, usedRunnerDefault: false, droppedRefs: [], droppedDueAts: [], seconds: 1, costUSD: nil, memory: memory))
        }
        var todos: [Todo] = []
        for message in input.messenger?.messages ?? [] {
            todos.append(Todo(refs: [.chat(roomID: message.roomID, messageID: message.id)], title: message.text, nextAction: "답장", place: "1:1", receivedAt: message.sentAt)!)
        }
        for task in input.tasks?.tasks ?? [] where task.isNew {
            todos.append(Todo(refs: [.task(postID: task.id)], title: task.subject, nextAction: "확인", place: "FE", receivedAt: task.updatedAt)!)
        }
        for message in input.mail?.messages ?? [] {
            todos.append(Todo(refs: [.mail(uidValidity: message.uidValidity, uid: message.uid)], title: message.subject, nextAction: "회신", place: message.from, receivedAt: message.receivedAt)!)
        }
        // 전체 브리핑은 할 일이 없어도 대화 요약을 낸다.
        let digests = input.kind == .full ? [Digest(source: .chat, place: "1:1", text: "오늘 대화")] : []
        let briefing = Briefing(kind: input.kind, createdAt: Date(), runner: kind.name, todos: todos, digests: digests, coverage: Coverage(checked: [.chat: todos.count]))
        return .success(RunReport(briefing: briefing, usedRunnerDefault: false, droppedRefs: [], droppedDueAts: [], seconds: 1, costUSD: nil, memory: memory))
    }
}

@MainActor
final class WatchHarness {
    let dooray = FakeDooray()
    let runner = FakeRunner()
    let directory: URL
    let store: BriefingStore
    var now: Date
    /// 감시기의 일. 단계 진행(`progress`)은 `progress`에 따로 모은다.
    var events: [WatchEvent] = []
    /// 감시기가 알린 진행을 차례대로.
    var progress: [RunProgress] = []
    var settings = BriefingSettings(slack: SlackSettings(enabled: false))
    var isOn = true
    /// 오늘 전체 브리핑. 실시간 감시 테스트가 일정에 흔들리지 않도록 기본은 꺼짐이다.
    var fullOn = false
    /// 감시기가 읽고 보태는 메모리. `useMemory()` 전에는 없다.
    private(set) var memory: MemoryStore?
    /// 감시기의 Jev 판정기. `useJudge()` 전에는 없다.
    private(set) var judge: FakeJudge?
    /// 감시기의 소속 추정기. `useTeamGuesser()` 전에는 없다.
    private(set) var teamGuesser: FakeTeamGuesser?
    private(set) var watcher: Watcher!

    init(at start: String = "2026-12-02T10:00:00+09:00") throws {
        let base = ProcessInfo.processInfo.environment["TODOORAY_TEST_SCRATCH"].map { URL(filePath: $0) }
            ?? FileManager.default.temporaryDirectory
        directory = base.appending(path: "watcher-tests/\(UUID().uuidString)")
        store = BriefingStore(directory: directory, timeZone: seoul)
        now = at(start)
        settings.realtime.enabled = true
        watcher = makeWatcher()
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    /// 같은 폴더의 커서로 새 감시기를 만든다. 앱을 다시 켠 것과 같다.
    func makeWatcher() -> Watcher {
        let watcher = Watcher(runner: runner, store: store, cursorFile: BriefingCursorFile(directory: directory), memory: memory, judge: judge, teamGuesser: teamGuesser, timeZone: seoul) { [unowned self] in self.now }
        watcher.onEvent = { [unowned self] event in
            if case .progress(let value) = event {
                self.progress.append(value)
            } else {
                self.events.append(event)
            }
        }
        return watcher
    }

    func restart() {
        watcher = makeWatcher()
    }

    /// 기록과 같은 폴더의 메모리를 붙인 감시기로 바꾼다.
    func useMemory() -> MemoryStore {
        let store = MemoryStore(directory: directory, timeZone: seoul)
        memory = store
        watcher = makeWatcher()
        return store
    }

    /// 가짜 판정기를 붙인 감시기로 바꾼다. 토글은 따로 켠다.
    func useJudge() -> FakeJudge {
        let fake = FakeJudge()
        judge = fake
        watcher = makeWatcher()
        return fake
    }

    /// 가짜 소속 추정기를 붙인 감시기로 바꾼다. 토글은 따로 켠다.
    func useTeamGuesser() -> FakeTeamGuesser {
        let fake = FakeTeamGuesser()
        teamGuesser = fake
        watcher = makeWatcher()
        return fake
    }

    var config: WatchConfig { WatchConfig(isOn: isOn, fullOn: fullOn, settings: settings) }

    /// 시계를 옮겨 틱 하나를 돌리고, 그 틱이 시작한 실행이 끝날 때까지 기다린다. 그 틱의 일을 돌려준다.
    @discardableResult
    func tick(_ time: String, waitForRun: Bool = true) async -> [WatchEvent] {
        now = at(time)
        let before = events.count
        await watcher.tick(config: config, sources: dooray)
        if waitForRun { await watcher.waitForRun() }
        return Array(events[before...])
    }

    func stored() async throws -> [Briefing] {
        try await store.record(for: day("2026-12-02")).briefings
    }
}

private let room = "201"

func names(_ events: [WatchEvent]) -> [String] {
    events.map { event in
        switch event {
        case .turnedOff: "turnedOff"
        case .outsideHours: "outsideHours"
        case .checked: "checked"
        case .detected(let count, _): "detected(\(count))"
        case .waitingForFull: "waitingForFull"
        case .runStarted(let count, _): "runStarted(\(count))"
        case .fullStarted: "fullStarted"
        case .delivered(let briefing): briefing.kind == .full ? "deliveredFull(\(briefing.todos.count))" : "delivered(\(briefing.todos.count))"
        case .modelFellBack: "modelFellBack"
        case .runFailed(_, _, let pending): "runFailed(\(pending))"
        case .doorayUnauthorized: "doorayUnauthorized"
        case .progress: "progress"
        case .runAbandoned: "runAbandoned"
        }
    }
}

@MainActor
@Suite struct WatcherTests {
    @Test func theFirstTickOnlySetsBaselines() async throws {
        let harness = try WatchHarness()
        await harness.dooray.send("7000", in: room, at: "2026-12-02T09:40:00+09:00")

        let events = await harness.tick("2026-12-02T10:00:00+09:00")

        #expect(events == [.checked(at: at("2026-12-02T10:00:00+09:00"))])
        #expect(await harness.runner.inputs.isEmpty)
        #expect(await harness.dooray.taskCalls.isEmpty)
        let cursor = harness.watcher.saved
        #expect(cursor.rooms == [room: at("2026-12-02T10:00:00+09:00")])
        #expect(cursor.chatCheckedAt == at("2026-12-02T10:00:00+09:00"))
        #expect(cursor.taskCheckedAt == at("2026-12-02T10:00:00+09:00"))
        #expect(BriefingCursorFile(directory: harness.directory).load() == cursor)
    }

    @Test func aDirectMessageRunsAndIsStoredOnce() async throws {
        let harness = try WatchHarness()
        await harness.tick("2026-12-02T10:00:00+09:00")
        await harness.dooray.send("7001", in: room, at: "2026-12-02T10:00:30+09:00")

        let events = await harness.tick("2026-12-02T10:01:00+09:00")

        #expect(names(events) == ["detected(1)", "runStarted(1)", "delivered(1)"])
        #expect(events.first == .detected(count: 1, runAt: at("2026-12-02T10:01:00+09:00")))
        let stored = try await harness.stored()
        #expect(stored.count == 1)
        #expect(stored.first?.todos.flatMap(\.refs) == [.chat(roomID: room, messageID: "7001")])
        #expect(stored.first?.createdAt == at("2026-12-02T10:01:00+09:00"))
        #expect(harness.watcher.machine.phase == .idle)
        #expect(harness.watcher.saved.rooms[room] == at("2026-12-02T10:01:00+09:00"))

        // 새 데이터가 없는 다음 틱은 실행하지 않는다.
        #expect(names(await harness.tick("2026-12-02T10:02:00+09:00")) == ["checked"])
        #expect(await harness.runner.inputs.count == 1)
    }

    @Test func pendingRequestsWaitForTheCooldownAndRunTogether() async throws {
        let harness = try WatchHarness()
        await harness.tick("2026-12-02T10:00:00+09:00")
        await harness.dooray.send("7001", in: room, at: "2026-12-02T10:00:30+09:00")
        await harness.tick("2026-12-02T10:01:00+09:00")

        await harness.dooray.send("7002", in: room, at: "2026-12-02T10:01:30+09:00")
        #expect(await harness.tick("2026-12-02T10:02:00+09:00") == [.detected(count: 1, runAt: at("2026-12-02T10:06:00+09:00"))])
        await harness.dooray.send("7003", in: "202", at: "2026-12-02T10:03:30+09:00")
        #expect(await harness.tick("2026-12-02T10:04:00+09:00") == [.detected(count: 2, runAt: at("2026-12-02T10:06:00+09:00"))])
        #expect(await harness.tick("2026-12-02T10:05:00+09:00") == [])
        #expect(harness.watcher.machine.pending.count == 2)

        #expect(names(await harness.tick("2026-12-02T10:06:00+09:00")) == ["runStarted(2)", "delivered(2)"])
        let input = try #require(await harness.runner.inputs.last)
        #expect(Set(input.messenger?.messages.map(\.id) ?? []) == ["7002", "7003"])
        #expect(input.kind == .realtime)
        #expect(input.context.me?.name == "김담당")
        #expect(input.tasks == nil)
        #expect(input.slack == nil)
    }

    @Test func aFailureKeepsThePendingRequestsAndRetriesAfterTheCooldown() async throws {
        let harness = try WatchHarness()
        await harness.tick("2026-12-02T10:00:00+09:00")
        await harness.runner.failNext(.failed(exitCode: 3))
        await harness.runner.failNext(.timedOut)
        await harness.dooray.send("7001", in: room, at: "2026-12-02T10:00:30+09:00")

        let first = await harness.tick("2026-12-02T10:01:00+09:00")
        #expect(names(first) == ["detected(1)", "runStarted(1)", "runFailed(1)"])
        #expect(first.last == .runFailed(.failed(exitCode: 3), runner: .claude, pending: 1))
        #expect(harness.watcher.machine.phase == .failed(.failed(exitCode: 3), retryAt: at("2026-12-02T10:06:00+09:00")))
        // 실패하는 동안 처리한 범위는 그대로다. 이 방은 기준 시각 뒤에 처음 봤으므로 파일에는 아직 없고,
        // 다시 켜면 10:00부터 다시 읽는다.
        #expect(harness.watcher.saved.rooms[room] == nil)
        #expect(harness.watcher.saved.chatCheckedAt == at("2026-12-02T10:00:00+09:00"))

        // 실패 상태에서 들어온 요청은 대기 수만 바꾼다.
        await harness.dooray.send("7002", in: room, at: "2026-12-02T10:02:30+09:00")
        #expect(await harness.tick("2026-12-02T10:03:00+09:00") == [.detected(count: 2, runAt: at("2026-12-02T10:06:00+09:00"))])
        #expect(await harness.tick("2026-12-02T10:05:00+09:00") == [])

        #expect(names(await harness.tick("2026-12-02T10:06:00+09:00")) == ["runStarted(2)", "runFailed(2)"])
        #expect(names(await harness.tick("2026-12-02T10:11:00+09:00")) == ["runStarted(2)", "delivered(2)"])
        let inputs = await harness.runner.inputs
        #expect(inputs.count == 3)
        #expect(Set(inputs.last?.messenger?.messages.map(\.id) ?? []) == ["7001", "7002"])
        #expect(harness.watcher.machine.pending.isEmpty)
        #expect(harness.watcher.saved.rooms[room] == at("2026-12-02T10:11:00+09:00"))
        #expect(try await harness.stored().count == 1)
    }

    @Test func aNewlyAssignedTaskIsSeenOnTheTaskPoll() async throws {
        let harness = try WatchHarness()
        await harness.tick("2026-12-02T10:00:00+09:00")
        await harness.dooray.assign("801", at: "2026-12-02T10:04:00+09:00")
        for minute in 1...9 {
            #expect(names(await harness.tick("2026-12-02T10:0\(minute):00+09:00")) == ["checked"])
        }
        #expect(await harness.dooray.taskCalls.isEmpty)

        let events = await harness.tick("2026-12-02T10:10:00+09:00")
        #expect(names(events) == ["detected(1)", "runStarted(1)", "delivered(1)"])
        #expect(await harness.dooray.taskCalls == [at("2026-12-02T10:00:00+09:00")])
        let input = try #require(await harness.runner.inputs.last)
        #expect(input.tasks?.tasks.map(\.id) == ["801"])
        #expect(input.tasks?.since == at("2026-12-02T10:00:00+09:00"))
        #expect(harness.watcher.saved.taskCheckedAt == at("2026-12-02T10:10:00+09:00"))
    }

    @Test func myOwnAndGroupChatterDoNotRun() async throws {
        let harness = try WatchHarness()
        await harness.dooray.openRoom("301", kind: .group)
        await harness.tick("2026-12-02T10:00:00+09:00")
        await harness.dooray.send("7001", in: room, at: "2026-12-02T10:00:20+09:00", from: nil)
        await harness.dooray.send("7002", in: "301", at: "2026-12-02T10:00:40+09:00", text: "점심 뭐 먹을까요")

        #expect(names(await harness.tick("2026-12-02T10:01:00+09:00")) == ["checked"])
        #expect(await harness.runner.inputs.isEmpty)
        // 브리핑할 것이 없었으므로 읽은 범위를 처리한 것으로 친다.
        #expect(harness.watcher.saved.rooms["301"] == at("2026-12-02T10:01:00+09:00"))
    }

    @Test func aRoomFirstSeenAfterTheBaselineIsReadFromTheLastCheck() async throws {
        let harness = try WatchHarness()
        await harness.tick("2026-12-02T10:00:00+09:00")
        // 지난 확인 전의 메시지는 알리지 않고, 그 뒤의 메시지만 본다.
        await harness.dooray.send("7001", in: "202", at: "2026-12-02T09:59:00+09:00")
        await harness.dooray.send("7002", in: "202", at: "2026-12-02T10:00:30+09:00")

        #expect(names(await harness.tick("2026-12-02T10:01:00+09:00")) == ["detected(1)", "runStarted(1)", "delivered(1)"])
        #expect(await harness.runner.inputs.last?.messenger?.messages.map(\.id) == ["7002"])
        let calls = await harness.dooray.messengerCalls
        #expect(calls.last?.defaultSince == at("2026-12-02T10:00:00+09:00"))
    }

    @Test func outsideWorkHoursNothingIsRead() async throws {
        let harness = try WatchHarness(at: "2026-12-02T19:00:00+09:00")
        #expect(await harness.tick("2026-12-02T19:00:00+09:00") == [.outsideHours(nextStart: at("2026-12-03T09:30:00+09:00"))])
        #expect(await harness.tick("2026-12-02T19:01:00+09:00") == [])
        #expect(await harness.dooray.messengerCalls.isEmpty)
        #expect(names(await harness.tick("2026-12-03T09:30:00+09:00")) == ["checked"])
    }

    @Test func whenOffNothingIsReadAndTurningOffDropsThePendingRequests() async throws {
        let harness = try WatchHarness()
        harness.isOn = false
        #expect(await harness.tick("2026-12-02T10:00:00+09:00") == [])
        #expect(await harness.dooray.messengerCalls.isEmpty)

        harness.isOn = true
        harness.settings.realtime.cooldownMinutes = 30
        await harness.tick("2026-12-02T10:01:00+09:00")
        await harness.dooray.send("7001", in: room, at: "2026-12-02T10:01:30+09:00")
        #expect(names(await harness.tick("2026-12-02T10:02:00+09:00")) == ["detected(1)", "runStarted(1)", "delivered(1)"])
        await harness.dooray.send("7002", in: room, at: "2026-12-02T10:02:30+09:00")
        #expect(await harness.tick("2026-12-02T10:03:00+09:00") == [.detected(count: 1, runAt: at("2026-12-02T10:32:00+09:00"))])
        #expect(harness.watcher.machine.pending.count == 1)

        harness.isOn = false
        #expect(await harness.tick("2026-12-02T10:04:00+09:00") == [.turnedOff])
        #expect(harness.watcher.machine.pending.isEmpty)
        #expect(await harness.dooray.messengerCalls.count == 3)
    }

    @Test func alreadyReportedItemsAreNotAnnouncedAgain() async throws {
        let harness = try WatchHarness()
        try await harness.store.append(briefing([todo(.chat(roomID: room, messageID: "7001"))], at: "2026-12-02T09:50:00+09:00"))
        await harness.tick("2026-12-02T10:00:00+09:00")
        await harness.dooray.send("7001", in: room, at: "2026-12-02T10:00:30+09:00")

        #expect(names(await harness.tick("2026-12-02T10:01:00+09:00")) == ["checked"])
        #expect(await harness.runner.inputs.isEmpty)
    }

    @Test func aRestartReadsThePendingRangeAgain() async throws {
        let harness = try WatchHarness()
        await harness.tick("2026-12-02T10:00:00+09:00")
        await harness.runner.failNext(.emptyAnswer)
        await harness.dooray.send("7001", in: room, at: "2026-12-02T10:00:30+09:00")
        await harness.tick("2026-12-02T10:01:00+09:00")

        harness.restart()
        #expect(harness.watcher.saved.rooms[room] == nil)
        #expect(harness.watcher.saved.chatCheckedAt == at("2026-12-02T10:00:00+09:00"))
        #expect(names(await harness.tick("2026-12-02T10:02:00+09:00")) == ["detected(1)", "runStarted(1)", "delivered(1)"])
        #expect(await harness.runner.inputs.last?.messenger?.messages.map(\.id) == ["7001"])
    }

    @Test func runNowSkipsTheCooldownButNotARunningBriefing() async throws {
        let harness = try WatchHarness()
        await harness.tick("2026-12-02T10:00:00+09:00")
        await harness.dooray.send("7001", in: room, at: "2026-12-02T10:00:30+09:00")
        await harness.tick("2026-12-02T10:01:00+09:00")
        await harness.dooray.send("7002", in: room, at: "2026-12-02T10:01:30+09:00")
        await harness.dooray.assign("801", at: "2026-12-02T10:01:40+09:00")
        await harness.tick("2026-12-02T10:02:00+09:00")
        #expect(harness.watcher.machine.runAt == at("2026-12-02T10:06:00+09:00"))

        harness.now = at("2026-12-02T10:02:30+09:00")
        await harness.runner.hold()
        #expect(await harness.watcher.runNow(config: harness.config, sources: harness.dooray))
        // 업무 확인 주기도 건너뛰었다.
        #expect(await harness.dooray.taskCalls == [at("2026-12-02T10:00:00+09:00")])
        #expect(harness.watcher.isRunning)
        #expect(!(await harness.watcher.runNow(config: harness.config, sources: harness.dooray)))
        await harness.runner.release()
        await harness.watcher.waitForRun()
        #expect(try await harness.stored().last?.todos.flatMap(\.refs) == [.chat(roomID: room, messageID: "7002"), .task(postID: "801")])
    }

    @Test func requestsDuringARunWaitForTheNextOne() async throws {
        let harness = try WatchHarness()
        await harness.tick("2026-12-02T10:00:00+09:00")
        await harness.runner.hold()
        await harness.dooray.send("7001", in: room, at: "2026-12-02T10:00:30+09:00")
        await harness.tick("2026-12-02T10:01:00+09:00", waitForRun: false)
        #expect(harness.watcher.isRunning)

        await harness.dooray.send("7002", in: room, at: "2026-12-02T10:01:30+09:00")
        #expect(await harness.tick("2026-12-02T10:02:00+09:00", waitForRun: false) == [])
        #expect(harness.watcher.machine.pending.count == 1)

        harness.now = at("2026-12-02T10:03:00+09:00")
        await harness.runner.release()
        await harness.watcher.waitForRun()
        #expect(names(Array(harness.events.suffix(2))) == ["delivered(1)", "detected(1)"])
        #expect(harness.watcher.machine.runAt == at("2026-12-02T10:08:00+09:00"))
        // 실행이 읽은 범위까지만 처리했다. 7002는 아직 처리하지 않았다.
        #expect(harness.watcher.saved.rooms[room] == at("2026-12-02T10:01:00+09:00"))

        #expect(names(await harness.tick("2026-12-02T10:08:00+09:00")) == ["runStarted(1)", "delivered(1)"])
        #expect(await harness.runner.inputs.last?.messenger?.messages.map(\.id) == ["7002"])
    }

    @Test func aRunStillFinishesAfterTheWatcherIsTurnedOff() async throws {
        let harness = try WatchHarness()
        await harness.tick("2026-12-02T10:00:00+09:00")
        await harness.runner.hold()
        await harness.dooray.send("7001", in: room, at: "2026-12-02T10:00:30+09:00")
        await harness.tick("2026-12-02T10:01:00+09:00", waitForRun: false)

        harness.isOn = false
        #expect(await harness.tick("2026-12-02T10:02:00+09:00", waitForRun: false) == [.turnedOff])
        await harness.runner.release()
        await harness.watcher.waitForRun()

        #expect(try await harness.stored().count == 1)
        #expect(names(Array(harness.events.suffix(1))) == ["turnedOff"])
    }

    @Test func slackIsReadOnlyWhenTheSettingsAllowTheRunner() async throws {
        let harness = try WatchHarness()
        harness.settings.slack = SlackSettings(enabled: true, workspace: "example")
        try await harness.store.append(briefing([todo(.slack(channelID: "C0123", ts: "1764636000.000100"))], at: "2026-12-02T09:50:00+09:00"))
        await harness.tick("2026-12-02T10:00:00+09:00")
        await harness.dooray.send("7001", in: room, at: "2026-12-02T10:00:30+09:00")
        await harness.tick("2026-12-02T10:01:00+09:00")

        let input = try #require(await harness.runner.inputs.last)
        #expect(input.slack == SlackCheckpoint(checkedAt: nil, reported: [.slack(channelID: "C0123", ts: "1764636000.000100")]))
        #expect(input.context.slackWorkspace == "example")
        // 가짜 실행기의 답에는 Slack 실패가 없으므로 확인 시각이 이 실행의 시각으로 간다.
        #expect(harness.watcher.saved.slackCheckedAt == at("2026-12-02T10:01:00+09:00"))

        // Codex는 사용자가 허용했을 때만 읽는다.
        harness.settings.realtime.runner = .codex
        await harness.dooray.send("7002", in: room, at: "2026-12-02T10:05:30+09:00")
        await harness.tick("2026-12-02T10:06:00+09:00")
        #expect(await harness.runner.inputs.last?.slack == nil)

        harness.settings.slack.allowCodex = true
        await harness.dooray.send("7003", in: room, at: "2026-12-02T10:10:30+09:00")
        await harness.tick("2026-12-02T10:11:00+09:00")
        #expect(await harness.runner.inputs.last?.slack?.checkedAt == at("2026-12-02T10:01:00+09:00"))
    }

    @Test func anUnauthorizedTokenIsReported() async throws {
        let harness = try WatchHarness()
        await harness.dooray.failNextScan(with: .unauthorized)
        #expect(await harness.tick("2026-12-02T10:00:00+09:00") == [.doorayUnauthorized(pending: 0)])
        await harness.dooray.failNextScan(with: .network(.notConnectedToInternet))
        #expect(await harness.tick("2026-12-02T10:01:00+09:00") == [])
        #expect(names(await harness.tick("2026-12-02T10:02:00+09:00")) == ["checked"])
    }
}

@Suite struct BriefingCursorTests {
    @Test func roundTripsThroughAPrivateFile() async throws {
        let base = ProcessInfo.processInfo.environment["TODOORAY_TEST_SCRATCH"].map { URL(filePath: $0) }
            ?? FileManager.default.temporaryDirectory
        let directory = base.appending(path: "cursor-tests/\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = BriefingCursorFile(directory: directory)
        #expect(file.load() == BriefingCursor())

        let cursor = BriefingCursor(
            rooms: ["201": at("2026-12-02T10:01:00+09:00"), "202": at("2026-12-02T10:00:00+09:00")],
            chatCheckedAt: at("2026-12-02T10:01:00+09:00"),
            taskCheckedAt: at("2026-12-02T10:00:00+09:00"),
            slackCheckedAt: nil
        )
        try file.save(cursor)
        #expect(file.load() == cursor)
        let attributes = try FileManager.default.attributesOfItem(atPath: file.url.path)
        #expect((attributes[.posixPermissions] as? Int) == 0o600)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == [BriefingCursorFile.fileName])

        // 날짜 파일이 아니므로 기록 저장소의 날짜 목록에 나오지 않는다.
        let store = BriefingStore(directory: directory, timeZone: seoul)
        #expect(try await store.availableDays().isEmpty)
    }

    @Test func anUnreadableFileStartsOver() throws {
        let base = ProcessInfo.processInfo.environment["TODOORAY_TEST_SCRATCH"].map { URL(filePath: $0) }
            ?? FileManager.default.temporaryDirectory
        let directory = base.appending(path: "cursor-tests/\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = BriefingCursorFile(directory: directory)
        try Data(#"{"version": 9, "rooms": {}}"#.utf8).write(to: file.url)
        #expect(file.load() == BriefingCursor())
    }

    @Test func roomsNotSeenForTwoWeeksAreForgotten() {
        let cursor = BriefingCursor(rooms: ["old": at("2026-11-17T10:00:00+09:00"), "new": at("2026-12-01T10:00:00+09:00")])
        #expect(cursor.forgettingOldRooms(now: at("2026-12-02T10:00:00+09:00")).rooms.keys.sorted() == ["new"])
    }
}
