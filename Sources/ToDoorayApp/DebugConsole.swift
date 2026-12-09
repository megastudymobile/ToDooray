#if DEBUG
import AppKit
import Briefing
import DooraySync

/// Makes the real app scriptable in Debug builds. It is compiled out of Release.
///
/// Enabled with `TODOORAY_CONSOLE=1` when the binary inside the bundle is run from a shell.
/// One command per stdin line, one JSON object per stdout line:
///
///     state            {"type":"state", ...}
///     open             {"type":"panel","open":true,"tab":"tasks","windowNumber":123,"frame":[x,y,w,h]}:
///                      마지막에 보던 탭으로 연다(처음에는 업무 탭). 브리핑 탭은 `briefing open`으로 연다
///     close            {"type":"panel","open":false}
///     refresh          {"type":"ok"}, then state lines as the sync proceeds
///     settings         {"type":"window","name":"settings","windowNumber":456,"frame":[x,y,w,h]}
///     settings <tab>   위와 같고, 창을 `connect`, `filter`, `briefing` 탭으로 바꾼다
///     settings height <points>
///                      {"type":"ok"}: 브리핑 탭과 연결 탭의 높이를 바꾼다. 탭 전체를 한 장에 저장할 때 쓴다
///     hours            {"type":"window","name":"hours",…}: 브리핑 탭에서 요일별 시간 시트를 열고,
///                      시트가 뜬 뒤에 응답한다. `hours close`는 저장하지 않고 닫는다
///     onboarding       {"type":"onboarding",…}: 처음 켜기 창을 열고, 두 실행기의 로그인 상태를
///                      확인한 뒤에 응답한다. 상태는 구독 종류만 담는다
///     onboarding policy on|off   {"type":"onboarding",…}: 사내 정책 확인 체크
///     onboarding start {"type":"onboarding",…}: "브리핑 시작"을 누른다. 시작할 수 없으면 error
///     now <ISO 8601>   {"type":"ok"}, and the render clock is frozen there
///     filter <json>    {"type":"ok"}, and the task filter is set; `filter null` clears it.
///                      `{"directOnly":true}` hides tasks that reach me only through a group
///     hide <taskId> tomorrow|monday|due
///                      {"type":"ok"}: 패널 우클릭 메뉴처럼 업무 하나를 숨긴다. 내일까지, 다음 주 월요일까지,
///                      마감이 바뀔 때까지
///     unhide <taskId>|all
///                      {"type":"ok"}: 설정 창의 "다시 보기"와 "모두 다시 보기"
///     stale <days>|off {"type":"ok"}: 오래 밀린 업무로 접는 기준 일수. off는 접지 않는다
///     due <taskId> tomorrow|friday|monday|week|none|<ISO 8601>
///                      우클릭 메뉴의 "마감일 변경"처럼 Dooray에 마감을 보내고, 끝나면 {"type":"ok"} 또는
///                      {"type":"error","message":<패널 카드 문구>}. none은 마감을 없앤다
///     undo             {"type":"ok"}|error: 결과 카드의 "되돌리기"
///     done <taskId> [댓글]
///                      {"type":"ok"}|error: 완료 카드의 "완료로 바꾸기". 댓글이 있으면 먼저 남긴다
///     edit done <taskId>
///                      {"type":"ok"}: "완료로 바꾸기…"의 카드를 연다. `edit dismiss`는 닫는다
///     edit pick <taskId>
///                      {"type":"window","name":"dueAlert",…}: "날짜 고르기…"의 알럿을 띄운다. 고르면 마감을 바꾼다.
///                      `edit cancel`은 고르지 않고 닫는다
///     sort urgency|priority|recentlyUpdated|project
///                      {"type":"ok"}: "오늘" 제목 옆 정렬 메뉴
///     click <x> <y>    {"type":"ok"}: 열린 패널의 한 점을 마우스로 누른다. 좌표는 패널 창의 왼쪽 위에서 잰
///                      포인트다. 달력 풀다운처럼 손으로만 열리는 것을 확인할 때 쓴다
///     scroll <x> <y> <dy>  {"type":"ok"}: 열린 패널의 한 점에서 휠을 dy 포인트 굴린다. 양수면 아래 내용이
///                      올라온다. 좌표는 click과 같고, 그 점의 뷰에 바로 넘겨 커서를 옮기지 않는다
///     windows          {"type":"windows","windows":[…]}: 화면에 보이는 앱의 창. 패널이 띄운 보조 창을 찾는다
///     choices          {"type":"choices","projects":[…]}, the settings list with each project's milestone load
///     milestones <id>  {"type":"milestones", ...} once the project's milestone load settles
///     appearance light|dark|system
///                      {"type":"ok"}: 앱 전체의 라이트·다크를 바꾼다(`NSApp.appearance`). 시스템 설정을
///                      건드리지 않고 다크 화면을 저장할 때 쓴다. system은 시스템 설정을 다시 따른다
///     quit             the process exits
///
/// 패널의 브리핑 탭은 저장소만 읽으므로 fixture로 처음부터 끝까지 움직일 수 있다:
///
///     briefing load <file.json>        {"type":"loaded","day":"2026-12-02","briefings":3,"actions":1}.
///                                      날짜 기록 fixture를 저장소의 덧붙이기 경로로 쓴다.
///                                      이미 파일이 있는 날짜는 거절한다
///     briefing open [YYYY-MM-DD [briefingId]]
///                                      {"type":"briefing", ...}: 그 날짜(생략하면 오늘)로 패널의
///                                      브리핑 탭을 열고, 다 그린 뒤에 응답한다. briefingId를 주면 알림을 눌렀을
///                                      때처럼 그 버블로 스크롤하고 `focus`에 그 줄이 나온다
///     briefing filter all|open         {"type":"briefing", ...}: "전체" 또는 "미처리만"으로 바꾼다
///     briefing act done|notTodo|undo <ref>
///                                      {"type":"briefing", ...}: 행동을 오늘 파일에 덧붙인 뒤
///                                      응답한다. 예: `briefing act done task:12`
///     briefing status on|off           {"type":"briefing", ...}: on은 기본 브리핑 설정을 쓴다.
///                                      빈 상태와 아래 줄을 확인할 때 쓴다
///     briefing settings [json]         {"type":"briefingSettings","briefing":{…}}: 브리핑 탭의 값을
///                                      바꾼다. 생략하면 읽기만 한다. JSON은
///                                      `{"enabled":true,"onboarded":true,"settings":{…}}`이고 빠진 키는
///                                      기본값이다. `settings`는 `BriefingSettings`의 JSON이다
///     briefing retention <today|days7|days30|days90|year1>
///                                      {"type":"retention",…}: 탭의 보관 기간 선택과 같다. 줄이면
///                                      확인 창을 띄우고 `pending`에 지울 날짜를 담는다
///     briefing retention confirm|cancel
///                                      {"type":"retention",…}: 확인 창의 "지우기" 또는 "취소".
///                                      지우기는 저장한 뒤 오래된 날짜 파일을 지우고 응답한다
///     briefing seen <ISO 8601>         {"type":"briefing", ...}: 이 시각 뒤의 브리핑 앞에
///                                      "여기부터 새 브리핑" 표시를 그린다
///
/// 메뉴바·패널의 브리핑 상태와 macOS 알림:
///
///     briefing state <json>            {"type":"ok"}, 그리고 상태 줄. 브리핑 상태를 바로 넣는다.
///                                      알림은 보내지 않는다. `state`는 off, outsideHours
///                                      (nextStart), idle(lastChecked, nextFull), detected(count,
///                                      runAt), running(count, startedAt), unread(count, title, at,
///                                      briefingId), problem(problem, runner, pending) 중 하나.
///                                      problem은 runnerMissing, loginRequired, timedOut,
///                                      doorayAuth, runFailed. 예: `briefing state {"state":"problem",
///                                      "problem":"loginRequired","runner":"claude","pending":2}`
///     briefing notify <file.json> [summary|count]
///                                      {"type":"notified","state":…,"posts":[{"id","title","body",
///                                      "error"}]}. 브리핑 하나의 fixture를 저장소에 덧붙이고(이미
///                                      있으면 그대로) 감시기와 같은 경로(`handleBriefing(.delivered)`)로
///                                      알림을 보낸다. `error`는 보내지 못한 이유
///     notifications                    {"type":"notifications","authorization":…,"delivered":[…]}:
///                                      알림 권한과 알림 센터에 쌓인 알림(`getDeliveredNotifications`)
///     notifications request            위와 같고, 그 전에 알림 권한을 요청한다. 정하지 않았으면
///                                      macOS 대화상자가 뜨므로 사람이 실행한다
///     notifications click briefing:<id>@<YYYY-MM-DD>|settings
///                                      알림을 눌렀을 때와 같은 경로(`Notifier.open(userInfo:)`)로
///                                      연다. 브리핑이면 브리핑 탭이 열린 뒤 {"type":"briefing", ...},
///                                      설정이면 {"type":"window","name":"settings", ...}
///
///     slack            {"type":"slack","statuses":{"claude":{…},"codex":{…}}}: 연결 탭이 아는 실행기별
///                      Slack 상태. 연결 탭을 연 뒤에는 오늘 브리핑의 확인 범위도 반영돼 있다
///     slack probe [claude|codex]
///                      위와 같고, 그 전에 그 실행기(생략하면 브리핑 실행기)로 "지금 확인"을 실제로
///                      돌린다. 실행기에 묻는 것은 채널 목록 한 번이고, 상태에는 워크스페이스 이름과
///                      채널 수만 담긴다. 메시지 글은 나오지 않는다
///
///     mail             {"type":"mail","hasAccount":…,"enabled":…,"active":…,"status":…,"checking":…,
///                      "watcherReadsMail":…}: 연결 탭의 메일 계정 상태와 감시기가 메일을 읽을 수 있는지.
///                      주소와 비밀번호는 담지 않는다
///     mail force connected|authFailed|unreachable|failed|none
///                      위와 같고, 그 전에 상태를 바로 넣는다. 화면 캡처용이다
///
///     snapshot settings|briefing|panel|onboarding|sheet|memory <png path>
///                                      {"type":"snapshot","name":…,"path":…,"size":[w,h]}: 열린
///                                      창을 cacheDisplay(in:to:)로 그려 PNG로 저장한다. `sheet`는
///                                      설정 창(없으면 처음 켜기 창)에 붙은 시트나 확인 창이다.
///                                      `screencapture -l`과 달리 화면 기록 권한이 필요 없다.
///                                      Liquid Glass 같은 효과 레이어는 그려지지 않는다
///
/// 브리핑 감시기(실시간 브리핑과 오늘 전체 브리핑). 시계를 옮기며 heartbeat를 돌리므로 한 시간치
/// 확인을 몇 초에 돌린다:
///
///     briefing tick <ISO 8601>         {"type":"tick","at":…,"started":["full"|"realtime"],"watch":{…}}.
///                                      시계를 그 시각에 멈추고 분 단위 heartbeat를 한 번 돌린다(작업
///                                      목록 동기화, 감시 확인, 전체 브리핑 차례 확인). 동기화, 확인,
///                                      그 틱이 시작한 AI 실행이 모두 끝난 뒤에 응답한다. `started`는
///                                      그 틱이 시작한 실행의 종류다. 전체 브리핑 차례가 온 틱은
///                                      `["full"]`이고 그 틱은 실시간 확인을 하지 않는다. 시계가 멈춰
///                                      있는 동안(`TODOORAY_NOW`, `now`, 이 명령) 실제 heartbeat는
///                                      감시기를 돌리지 않는다
///     briefing watch                   {"type":"watch",…}: 상태(`phase`), 실행 중인 종류(`running`),
///                                      대기·실행 중 요청 수, 실행 시각, 모아 둔 메시지·업무 수, 두
///                                      커서(`live`: 읽은 범위, `saved`: 파일에 있는 처리한 범위)의
///                                      요약, 마지막 전체 브리핑 시각(`lastFullAt`)과 다음 시각(`nextFull`)
///     briefing now                     {"type":"ok","accepted":true|false}: 패널의 "지금 확인"과 같다.
///                                      확인과 그 실행이 끝난 뒤에 응답한다
///     briefing full                    {"type":"ok","accepted":true|false}: 브리핑 탭의 "지금 브리핑"과
///                                      같다. 일정과 관계없이 오늘 전체 브리핑을 실행하고, 수집과 그
///                                      실행이 끝난 뒤에 응답한다. 꺼져 있거나 실행 중이면 false
///
/// 감시기가 상태를 바꿀 때마다 {"type":"watchEvent","event":"detected"|"runStarted"|"fullStarted"|
/// "progress"|"runAbandoned"|"delivered"|"failed"|"modelFellBack"|"checked"|"waitingForFull"|
/// "outsideHours"|"turnedOff",…} 한 줄을 출력한다. `delivered`에는 브리핑 종류(`kind`), ID, 할 일의
/// ref가, `fullStarted`에는 일정의 실행 시각(`slot`, "지금 브리핑"이면 없음)이, `progress`에는 종류와
/// 지금 단계(`step`, 예: "slack 4/5")가 들어 있다. AI는 `TODOORAY_CLAUDE`·`TODOORAY_CODEX`로 바꾼다
/// (`tools/fake-runner/fake-runner.sh`). 실행기의 작업 폴더는 `TODOORAY_BRIEFINGS` 옆의 `runner`다.
///
/// briefing 응답에는 보고 있는 `day`, 날짜 화살표, 줄 종류 `kinds`(순서대로), 카드마다 줄 위치·ref·
/// 상태, 확인 요청 버블(`questions`)과 판단 규칙 제안(`suggestion`), 명령을 받은 때부터 응답까지의
/// `elapsedMs`가 들어 있다.
///
/// 카드의 제목이나 "원문"을 누르면 주소를 열지 않고 {"type":"openedSource","url":…} 한 줄을 출력한다.
/// 메신저 주소는 두레이 메신저 앱이 있으면 앱 주소로 바뀐 뒤 나온다.
///
/// 브리핑 메모리(`MemoryConsole.swift`). 메모리 파일은 `TODOORAY_BRIEFINGS` 폴더의 `memory.json`이다:
///
///     memory                           {"type":"memory","memory":{…},"page":{…},"error":…}: 저장된 메모리(파일과
///                                      같은 JSON)와 메모리 창이 보여 주는 요약(확인 요청 문장, 항목별 배지)
///     memory set <json>                위와 같고, 그 전에 메모리를 통째로 바꾼다. JSON은 `memory.json`과 같은
///                                      모양(`{"version":1,"me":{},"rules":[],"people":{},…}`)이다
///     memory learn <json>              {"type":"learned","result":{…}} 뒤에 메모리 줄. 전체 브리핑이 낸 것처럼
///                                      제안을 보탠다. JSON은 `memory.py learn --json`과 같은 모양이다.
///                                      규칙에 맞지 않으면 error에 이유가 나온다
///     memory open [person|project|term]
///                                      {"type":"window","name":"memory",…}: 메모리 창을 그 탭으로 연다
///     memory answer <json>             {"type":"briefing",…}: 확인 요청 버블의 "저장"과 같은 길로 답한다.
///                                      `{"kind":"person","name":"천예시","fields":{"team":"QA팀","role":"파트장"}}`
///     memory mute <kind> <name>        {"type":"briefing",…}: 확인 요청 버블의 "묻지 않기"
///     briefing rule edit <문장>         {"type":"briefing",…}: 판단 규칙 제안의 문장을 고친다
///     briefing rule save|once          {"type":"briefing",…}: 제안의 "규칙으로 저장" 또는 "이번만"
///
/// A state line is also printed whenever the app state, the update status or the menu bar
/// form changes, or an update check ends, so a driver waits for `"kind":"loaded"` or
/// `"update":{"checked":true,…}` instead of sleeping. `windowNumber` works with
/// `screencapture -l`. Closing stdin quits the app.
///
/// Two more Debug-only variables make a run hermetic. `TODOORAY_CONFIG=<file>` reads
/// `{"apiBase": …, "webBase": …, "token": …, "filter": …, "releasesURL": …}` into memory in
/// place of the Keychain and UserDefaults. `filter` is optional and takes the same JSON as the
/// command. Without `releasesURL` or `TODOORAY_RELEASES_URL` the run checks for no update.
/// `TODOORAY_NOW=<ISO 8601>` freezes the clock from launch, and `TODOORAY_VERSION=<x.y.z>`
/// pins the version the update check compares against.
/// `TODOORAY_BRIEFINGS=<dir>`는 브리핑 저장소를 Application Support 대신 그 폴더에 둔다.
/// `TODOORAY_CONFIG` 파일의 `briefing`은 브리핑 탭의 값이고 `briefing settings`와 같은 JSON이다.
/// `TODOORAY_LAUNCH_AGENTS=<dir>`는 기존 브리핑 감시 LaunchAgent를 `~/Library/LaunchAgents` 대신
/// 그 폴더에서 찾는다. 기존 설정 파일은 기존 브리핑과 같이 `DOORAY_BRIEFING_SETTINGS`나
/// `XDG_CONFIG_HOME`으로 가리킨다.
@MainActor
final class DebugConsole {
    static var isEnabled: Bool {
        ProcessInfo.processInfo.environment["TODOORAY_CONSOLE"] == "1"
    }

    let model: AppModel
    private let statusItem: StatusItemController
    private let panel: PanelController
    private let settingsWindow: SettingsWindowController
    let briefingTab: BriefingTab
    private let onboardingWindow: OnboardingWindowController
    let memoryWindow: MemoryWindowController
    /// `briefing tick`이 도는 동안 그 틱이 시작한 실행의 종류를 모은다.
    private var tickStarts: [String]?

    init(
        model: AppModel,
        statusItem: StatusItemController,
        panel: PanelController,
        settingsWindow: SettingsWindowController,
        briefingTab: BriefingTab,
        onboardingWindow: OnboardingWindowController,
        memoryWindow: MemoryWindowController
    ) {
        self.model = model
        self.statusItem = statusItem
        self.panel = panel
        self.settingsWindow = settingsWindow
        self.briefingTab = briefingTab
        self.onboardingWindow = onboardingWindow
        self.memoryWindow = memoryWindow
    }

    /// 브리핑 탭이 보이는 동안의 패널 창.
    var briefingPanel: NSWindow? {
        panel.shownTab == .briefing ? panel.visibleWindow : nil
    }

    func start() {
        Task { [weak self] in
            do {
                // 명령을 하나씩 처리해서, 드라이버의 다음 줄이 이전 응답의 상태를 보게 한다.
                for try await line in FileHandle.standardInput.bytes.lines {
                    await self?.handle(line)
                }
            } catch {}
            NSApp.terminate(nil)
        }
        rerunOnChange { [weak self] in self?.emitState() }
        statusItem.onChange = { [weak self] in self?.emitState() }
        model.onWatchEvent = { [weak self] event in
            guard let self else { return }
            switch event {
            case .runStarted: tickStarts?.append("realtime")
            case .fullStarted: tickStarts?.append("full")
            default: break
            }
            emit(WatchEventLine(event))
        }
        model.onOpenSource = { [weak self] url in self?.emit(OpenedSourceEvent(url: url.absoluteString)) }
    }

    private func openTask(_ id: String) -> DoorayTask? {
        model.state.snapshot?.tasks.first { $0.id == id }
    }

    private func handleDue(_ argument: String) async {
        let arguments = argument.split(separator: " ").map(String.init)
        let presets: [String: DuePreset] = ["tomorrow": .tomorrow, "friday": .thisFriday, "monday": .nextMonday, "week": .inAWeek]
        guard arguments.count == 2, let task = openTask(arguments[0]) else {
            emit(Reply(type: "error", message: "usage: due <open taskId> tomorrow|friday|monday|week|none|<ISO 8601>"))
            return
        }
        let due: Date?
        if arguments[1] == "none" {
            due = nil
        } else if let preset = presets[arguments[1]] {
            guard let day = preset.day(now: model.now, calendar: .current) else {
                emit(Reply(type: "error", message: "\(arguments[1]) is not offered today"))
                return
            }
            due = DuePreset.dueDate(on: day, keepingTimeOf: task.dueDate, calendar: .current)
        } else if let date = try? Date.ISO8601FormatStyle().parse(arguments[1]) {
            due = date
        } else {
            emit(Reply(type: "error", message: "usage: due <open taskId> tomorrow|friday|monday|week|none|<ISO 8601>"))
            return
        }
        await model.changeDue(of: task, to: due).value
        emitEditResult()
    }

    /// 고치기가 끝난 뒤의 응답. 패널 카드와 같은 문구를 싣는다.
    private func emitEditResult() {
        switch model.taskEdit {
        case .failed(let task, let failure):
            emit(Reply(type: "error", message: Copy.editFailure(task, failure)))
        case .finished(let outcome):
            emit(Reply(type: "ok", message: Copy.editOutcome(outcome, calendar: .current)))
        default:
            emit(Reply(type: "error", message: "the edit did not run"))
        }
    }

    private func handle(_ line: String) async {
        let words = line.split(separator: " ", maxSplits: 1).map(String.init)
        switch words.first {
        case "briefing":
            await handleBriefing(words.count == 2 ? words[1] : "")
        case "memory":
            await handleMemory(words.count == 2 ? words[1] : "")
        case "snapshot":
            snapshot(words.count == 2 ? words[1] : "")
        case "notifications":
            await handleNotifications(words.count == 2 ? words[1] : "")
        case "state":
            emitState()
        case "open":
            panel.open()
            emit(PanelEvent(panel))
        case "close":
            panel.close()
            emit(PanelEvent(panel))
        case "refresh":
            model.refresh(.manual)
            emit(Reply(type: "ok"))
        case "settings":
            var tab: SettingsTab?
            if words.count == 2, words[1].hasPrefix("height ") {
                guard let height = Double(words[1].dropFirst("height ".count)), height >= 200 else {
                    emit(Reply(type: "error", message: "usage: settings height <points>"))
                    return
                }
                settingsWindow.selection.briefingFormHeight = height
                settingsWindow.selection.connectFormHeight = height
                emit(Reply(type: "ok"))
                return
            }
            if words.count == 2 {
                guard let named = SettingsTab(rawValue: words[1]) else {
                    emit(Reply(type: "error", message: "usage: settings [connect | filter | briefing]"))
                    return
                }
                tab = named
            }
            settingsWindow.show(tab: tab)
            emit(WindowEvent(name: "settings", window: settingsWindow.visibleWindow))
        case "hours" where words.count == 1:
            settingsWindow.show(tab: .briefing)
            settingsWindow.selection.showsHours = true
            emit(WindowEvent(name: "hours", window: await waitForSheet()))
        case "hours" where words.count == 2 && words[1] == "close":
            settingsWindow.selection.showsHours = false
            emit(Reply(type: "ok"))
        case "onboarding":
            await handleOnboarding(words.count == 2 ? words[1] : "")
        case "slack":
            await handleSlack(words.count == 2 ? words[1] : "")
        case "mail":
            handleMail(words.count == 2 ? words[1] : "")
        case "now":
            guard words.count == 2, let date = try? Date.ISO8601FormatStyle().parse(words[1]) else {
                emit(Reply(type: "error", message: "usage: now <ISO 8601>"))
                return
            }
            model.freezeClock(at: date)
            emit(Reply(type: "ok"))
        case "filter":
            let json = words.count == 2 ? words[1] : ""
            guard let filter = json == "null" ? .showAll : try? JSONDecoder().decode(TaskFilter.self, from: Data(json.utf8)) else {
                emit(Reply(type: "error", message: "usage: filter <TaskFilter JSON> | filter null"))
                return
            }
            model.setFilter(filter)
            emit(Reply(type: "ok"))
        case "hide":
            let options: [String: TaskDisplay.HideOption] = [
                "tomorrow": .untilTomorrow, "monday": .untilNextMonday, "due": .untilDueChanges,
            ]
            // 맨 위 명령은 두 낱말로만 나누므로 인자를 다시 나눈다.
            let arguments = words.count == 2 ? words[1].split(separator: " ").map(String.init) : []
            guard arguments.count == 2, let option = options[arguments[1]],
                  let task = model.state.snapshot?.tasks.first(where: { $0.id == arguments[0] }) else {
                emit(Reply(type: "error", message: "usage: hide <open taskId> tomorrow|monday|due"))
                return
            }
            model.hide(task, option)
            emit(Reply(type: "ok"))
        case "unhide":
            guard words.count == 2 else {
                emit(Reply(type: "error", message: "usage: unhide <taskId>|all"))
                return
            }
            if words[1] == "all" { model.unhideAll() } else { model.unhide(words[1]) }
            emit(Reply(type: "ok"))
        case "stale":
            guard words.count == 2, words[1] == "off" || Int(words[1]).map({ $0 > 0 }) == true else {
                emit(Reply(type: "error", message: "usage: stale <days>|off"))
                return
            }
            model.setStaleAfterDays(Int(words[1]))
            emit(Reply(type: "ok"))
        case "due":
            await handleDue(words.count == 2 ? words[1] : "")
        case "undo":
            guard case .finished(.moved) = model.taskEdit else {
                emit(Reply(type: "error", message: "nothing to undo"))
                return
            }
            await model.undoDueChange().value
            emitEditResult()
        case "done":
            // 업무 ID 뒤의 나머지 전체가 댓글이다.
            let arguments = words.count == 2 ? words[1].split(separator: " ", maxSplits: 1).map(String.init) : []
            guard let id = arguments.first, let task = openTask(id) else {
                emit(Reply(type: "error", message: "usage: done <open taskId> [comment]"))
                return
            }
            await model.complete(task, comment: arguments.count == 2 ? arguments[1] : "").value
            emitEditResult()
        case "edit":
            let arguments = words.count == 2 ? words[1].split(separator: " ").map(String.init) : []
            if arguments == ["dismiss"] {
                model.dismissEdit()
                emit(Reply(type: "ok"))
                return
            }
            if arguments == ["cancel"] {
                DueDateAlert.cancel()
                emit(Reply(type: "ok"))
                return
            }
            guard arguments.count == 2, let task = openTask(arguments[1]), ["pick", "done"].contains(arguments[0]) else {
                emit(Reply(type: "error", message: "usage: edit pick|done <open taskId> | edit dismiss | edit cancel"))
                return
            }
            if arguments[0] == "done" {
                model.beginEdit(.confirmingDone(task))
                emit(Reply(type: "ok"))
                return
            }
            DueDateAlert.show(for: task, now: model.now) { [model] due in
                if let due { model.changeDue(of: task, to: due) }
            }
            emit(WindowEvent(name: "dueAlert", window: DueDateAlert.window))
        case "sort":
            guard words.count == 2, let sort = TaskSort(rawValue: words[1]) else {
                emit(Reply(type: "error", message: "usage: sort urgency|priority|recentlyUpdated|project"))
                return
            }
            model.setSort(sort)
            emit(Reply(type: "ok"))
        case "click":
            let numbers = words.count == 2 ? words[1].split(separator: " ").compactMap { Double($0) } : []
            guard numbers.count == 2, let window = panel.visibleWindow else {
                emit(Reply(type: "error", message: "usage: click <x> <y>, with the panel open"))
                return
            }
            // 창 좌표는 아래에서 위로 잰다.
            let point = NSPoint(x: numbers[0], y: window.frame.height - numbers[1])
            for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let event = NSEvent.mouseEvent(
                    with: kind, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
                ) {
                    NSApp.postEvent(event, atStart: false)
                }
            }
            emit(Reply(type: "ok"))
        case "scroll":
            let numbers = words.count == 2 ? words[1].split(separator: " ").compactMap { Double($0) } : []
            guard numbers.count == 3, let window = panel.visibleWindow else {
                emit(Reply(type: "error", message: "usage: scroll <x> <y> <dy>, with the panel open"))
                return
            }
            // 창 좌표는 아래에서 위로 잰다. 휠 이벤트를 그 점의 뷰에 바로 넘겨, 뷰가 스크롤 뷰까지 올려 보낸다.
            let point = NSPoint(x: numbers[0], y: window.frame.height - numbers[1])
            let onScreen = window.convertPoint(toScreen: point)
            let mainHeight = NSScreen.screens.first?.frame.height ?? 0
            guard let wheel = CGEvent(
                scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(-numbers[2]), wheel2: 0, wheel3: 0
            ) else {
                emit(Reply(type: "error", message: "could not make a scroll event"))
                return
            }
            // CGEvent 위치는 주 화면 왼쪽 위에서 잰다.
            wheel.location = CGPoint(x: onScreen.x, y: mainHeight - onScreen.y)
            wheel.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(window.windowNumber))
            wheel.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(window.windowNumber))
            guard let event = NSEvent(cgEvent: wheel),
                  let target = window.contentView?.hitTest(window.contentView?.convert(point, from: nil) ?? point)
            else {
                emit(Reply(type: "error", message: "no view under that point"))
                return
            }
            target.scrollWheel(with: event)
            emit(Reply(type: "ok"))
        case "windows":
            emit(WindowsEvent())
        case "choices":
            emit(ChoicesEvent(model: model))
        case "milestones":
            guard words.count == 2 else {
                emit(Reply(type: "error", message: "usage: milestones <projectId>"))
                return
            }
            let projectID = words[1]
            let load = model.loadMilestones(of: projectID)
            Task { [weak self] in
                await load.value
                guard let self else { return }
                self.emit(MilestonesEvent(projectID: projectID, load: self.model.milestoneLoads[projectID]))
            }
        case "appearance":
            let names: [String: NSAppearance.Name?] = ["light": .aqua, "dark": .darkAqua, "system": nil]
            guard words.count == 2, let name = names[words[1]] else {
                emit(Reply(type: "error", message: "usage: appearance light|dark|system"))
                return
            }
            NSApp.appearance = name.flatMap(NSAppearance.init(named:))
            emit(Reply(type: "ok"))
        case "quit":
            NSApp.terminate(nil)
        default:
            emit(Reply(type: "error", message: "unknown command"))
        }
    }

    private func emitState() {
        emit(DebugState(model: model, statusItem: statusItem, panel: panel))
    }

    // MARK: 브리핑

    private func handleBriefing(_ arguments: String) async {
        if arguments == "settings" || arguments.hasPrefix("settings ") {
            setBriefingSettings(String(arguments.dropFirst("settings".count)).trimmingCharacters(in: .whitespaces))
            return
        }
        if arguments.hasPrefix("retention ") {
            await changeRetention(String(arguments.dropFirst("retention ".count)))
            return
        }
        if arguments.hasPrefix("rule ") {
            await handleRuleSuggestion(String(arguments.dropFirst("rule ".count)))
            return
        }
        let started = ContinuousClock.now
        let feed = briefingTab.feed
        let words = arguments.split(separator: " ").map(String.init)
        switch (words.first, words.count) {
        case ("load", 2):
            await loadFixture(at: words[1])
            return
        case ("state", _):
            setBriefingState(String(arguments.dropFirst("state".count)).trimmingCharacters(in: .whitespaces))
            return
        case ("notify", 2), ("notify", 3):
            await notify(fixture: words[1], style: words.count == 3 ? words[2] : "summary")
            return
        case ("tick", 2):
            guard let date = try? Date.ISO8601FormatStyle().parse(words[1]) else {
                emit(Reply(type: "error", message: "usage: briefing tick <ISO 8601>"))
                return
            }
            tickStarts = []
            await model.debugHeartbeat(at: date)
            let started = tickStarts ?? []
            tickStarts = nil
            emit(TickEvent(at: date, started: started, watch: WatchSummary(model: model)))
            return
        case ("watch", 1):
            emit(WatchSummary(model: model))
            return
        case ("now", 1):
            let accepted = await model.briefNow().value
            await model.watcher?.waitForRun()
            emit(BriefNowReply(accepted: accepted))
            return
        case ("full", 1):
            let accepted = await model.briefFullNow().value
            await model.watcher?.waitForRun()
            emit(BriefNowReply(accepted: accepted))
            return
        case ("open", 1):
            await panel.showBriefing()
        case ("open", 2), ("open", 3):
            guard let day = LocalDay(words[1]) else {
                emit(Reply(type: "error", message: "usage: briefing open [YYYY-MM-DD [briefingId]]"))
                return
            }
            var focus: UUID?
            if words.count == 3 {
                guard let id = UUID(uuidString: words[2]) else {
                    emit(Reply(type: "error", message: "usage: briefing open [YYYY-MM-DD [briefingId]]"))
                    return
                }
                focus = id
            }
            await panel.showBriefing(day: day, focus: focus)
        case ("filter", 2):
            guard let filter = TranscriptFilter(rawValue: words[1]) else {
                emit(Reply(type: "error", message: "usage: briefing filter all|open"))
                return
            }
            feed.options.filter = filter
        case ("act", 3):
            guard let ref = ItemRef(words[2]), let kind = Self.actionKind(words[1], ref) else {
                emit(Reply(type: "error", message: "usage: briefing act done|notTodo|undo <ref>"))
                return
            }
            do throws(BriefingStoreError) {
                try await feed.act(kind)
            } catch {
                emit(Reply(type: "error", message: BriefingFeed.describe(error)))
                return
            }
        case ("status", 2) where ["on", "off"].contains(words[1]):
            feed.status = words[1] == "on" ? .on(BriefingSettings()) : .off
        case ("seen", 2):
            guard let date = try? Date.ISO8601FormatStyle().parse(words[1]) else {
                emit(Reply(type: "error", message: "usage: briefing seen <ISO 8601>"))
                return
            }
            feed.options.seenUntil = date
        default:
            emit(Reply(type: "error", message: "usage: briefing load|open|filter|act|status|seen|settings|retention|state|notify|tick|watch|now …"))
            return
        }
        // 응답 전에 그려서, 걸린 시간에 패널 갱신까지 들어가게 한다.
        if let window = briefingPanel {
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
        let elapsed = ContinuousClock.now - started
        emit(BriefingTabEvent(feed: feed, window: briefingPanel, elapsed: elapsed))
    }

    private static func actionKind(_ name: String, _ ref: ItemRef) -> UserAction.Kind? {
        switch name {
        case "done": .done(ref)
        case "notTodo": .notTodo(ref)
        case "undo": .undo(ref)
        default: nil
        }
    }

    /// 날짜 기록 fixture의 브리핑과 행동을 모두 저장소를 거쳐 덧붙인다. 파일이 앱이 쓰는 방식 그대로 만들어진다.
    private func loadFixture(at path: String) async {
        let store = briefingTab.feed.store
        let record: DayRecord
        do {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            record = try decoder.decode(DayRecord.self, from: Data(contentsOf: URL(filePath: path)))
        } catch {
            emit(Reply(type: "error", message: "cannot read \(path): \(error)"))
            return
        }
        let timeZone = TimeZone.current
        let instants = record.briefings.map(\.createdAt) + record.actions.map(\.at)
        guard instants.allSatisfy({ LocalDay(containing: $0, in: timeZone) == record.day }) else {
            emit(Reply(type: "error", message: "every briefing and action must fall on \(record.day) in \(timeZone.identifier)"))
            return
        }
        do throws(BriefingStoreError) {
            guard try await !store.availableDays().contains(record.day) else {
                emit(Reply(type: "error", message: "\(record.day) already has a file"))
                return
            }
            for briefing in record.briefings {
                try await store.append(briefing)
            }
            for action in record.actions {
                try await store.append(action)
            }
        } catch {
            emit(Reply(type: "error", message: BriefingFeed.describe(error)))
            return
        }
        if briefingPanel != nil {
            await briefingTab.feed.reload()
        }
        emit(LoadedEvent(day: record.day.description, briefings: record.briefings.count, actions: record.actions.count))
    }

    // MARK: 브리핑 설정

    private func setBriefingSettings(_ json: String) {
        if !json.isEmpty {
            do {
                model.setBriefing(try JSONDecoder().decode(BriefingPreferences.self, from: Data(json.utf8)))
            } catch {
                emit(Reply(type: "error", message: "usage: briefing settings [json]: \(error)"))
                return
            }
        }
        emit(BriefingSettingsEvent(briefing: model.briefing))
    }

    private func changeRetention(_ argument: String) async {
        let editor = settingsWindow.briefing.retention
        switch argument {
        case "confirm":
            guard editor.pending != nil else {
                emit(Reply(type: "error", message: "no retention change is waiting"))
                return
            }
            await editor.confirm()
        case "cancel":
            editor.cancel()
        default:
            guard let retention = Retention(rawValue: argument) else {
                emit(Reply(type: "error", message: "usage: briefing retention today|days7|days30|days90|year1|confirm|cancel"))
                return
            }
            await editor.request(retention)
        }
        emit(RetentionEvent(retention: model.briefing.settings.retention, editor: editor))
    }

    // MARK: Slack 연결

    private func handleSlack(_ argument: String) async {
        let slack = settingsWindow.briefing.slack
        let words = argument.split(separator: " ").map(String.init)
        switch (words.first, words.count) {
        case (nil, _):
            break
        case ("probe", 1), ("probe", 2):
            let settings = model.briefing.settings
            let runner = words.count == 2 ? RunnerName(rawValue: words[1]) : settings.realtime.runner
            guard let runner else {
                emit(Reply(type: "error", message: "usage: slack probe [claude|codex]"))
                return
            }
            await slack.check(runner, settings: settings).value
        default:
            emit(Reply(type: "error", message: "usage: slack | slack probe [claude|codex]"))
            return
        }
        emit(SlackEvent(slack))
    }

    private func handleMail(_ argument: String) {
        let mail = settingsWindow.briefing.mail
        let now = model.currentTime
        switch argument {
        case "": break
        case "force connected": mail.force(.connected(at: now))
        case "force authFailed": mail.force(.authFailed(at: now))
        case "force unreachable": mail.force(.unreachable(at: now))
        case "force failed": mail.force(.failed(at: now))
        case "force none": mail.force(nil)
        default:
            emit(Reply(type: "error", message: "usage: mail | mail force connected|authFailed|unreachable|failed|none"))
            return
        }
        emit(MailLine(mail, watcherReadsMail: model.watcher?.mailSource != nil))
    }

    private func handleOnboarding(_ argument: String) async {
        switch argument {
        case "":
            onboardingWindow.show()
            await onboardingWindow.accounts.refresh().value
        case "policy on", "policy off":
            guard let flow = onboardingWindow.flow else {
                emit(Reply(type: "error", message: "onboarding is not open"))
                return
            }
            flow.policyAccepted = argument == "policy on"
        case "start":
            guard onboardingWindow.start() else {
                emit(Reply(type: "error", message: "cannot start: check the policy box and log in to the chosen runner"))
                return
            }
        default:
            emit(Reply(type: "error", message: "usage: onboarding [policy on|off | start]"))
            return
        }
        // 응답 전에 그려서, 바로 뒤의 snapshot이 바뀐 화면을 저장하게 한다.
        if let window = onboardingWindow.visibleWindow {
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
        emit(OnboardingEvent(controller: onboardingWindow, model: model))
    }

    /// 설정 창에 시트가 붙을 때까지 2초까지 기다린다.
    private func waitForSheet() async -> NSWindow? {
        for _ in 0..<40 {
            if let sheet = settingsWindow.visibleSheet { return sheet }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return nil
    }

    // MARK: 브리핑 상태와 알림

    private func setBriefingState(_ json: String) {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let input: BriefingStateInput
        do {
            input = try decoder.decode(BriefingStateInput.self, from: Data(json.utf8))
        } catch {
            emit(Reply(type: "error", message: "usage: briefing state <json>: \(error)"))
            return
        }
        guard let state = input.state(timeZone: .current) else {
            emit(Reply(type: "error", message: "briefing state: missing or unknown fields for \(input.state)"))
            return
        }
        model.forceBriefing(state)
        emit(Reply(type: "ok"))
    }

    /// 브리핑 하나를 저장소에 덧붙이고 감시기와 같은 경로로 알림을 보낸다.
    private func notify(fixture path: String, style name: String) async {
        guard let style = NotifyStyle(rawValue: name) else {
            emit(Reply(type: "error", message: "usage: briefing notify <file.json> [summary|count]"))
            return
        }
        let briefing: Briefing
        do {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            briefing = try decoder.decode(Briefing.self, from: Data(contentsOf: URL(filePath: path)))
        } catch {
            emit(Reply(type: "error", message: "cannot read \(path): \(error)"))
            return
        }
        let store = briefingTab.feed.store
        let day = LocalDay(containing: briefing.createdAt, in: .current)
        do throws(BriefingStoreError) {
            if try await !store.record(for: day).briefings.contains(where: { $0.id == briefing.id }) {
                try await store.append(briefing)
            }
        } catch {
            emit(Reply(type: "error", message: BriefingFeed.describe(error)))
            return
        }
        if briefingPanel != nil {
            await briefingTab.feed.reload()
        }
        let posts = await model.handleBriefing(.delivered(briefing, nextFull: nil), notify: style).value
        emit(NotifiedEvent(briefingID: briefing.id, state: model.briefingState.name, posts: posts))
    }

    private func handleNotifications(_ argument: String) async {
        if argument.hasPrefix("click ") {
            await click(String(argument.dropFirst("click ".count)))
            return
        }
        guard let notifier = model.notifier, ["", "request"].contains(argument) else {
            emit(Reply(type: "error", message: "usage: notifications [request | click <target>]"))
            return
        }
        var requestError: String?
        if argument == "request" {
            do {
                _ = try await notifier.requestAuthorization()
            } catch {
                requestError = error.localizedDescription
            }
        }
        let authorization = await notifier.authorization()
        let delivered = await notifier.delivered()
        emit(NotificationsEvent(authorization: authorization.rawValue, requestError: requestError, delivered: delivered))
    }

    /// 알림 센터를 거치지 않고, 눌린 알림의 userInfo를 그대로 넘긴다.
    private func click(_ target: String) async {
        let userInfo: [String: String]
        if target == "settings" {
            userInfo = NotificationTarget.settings.userInfo
        } else if target.hasPrefix("briefing:"), let at = target.firstIndex(of: "@"),
                  let id = UUID(uuidString: String(target[target.index(target.startIndex, offsetBy: "briefing:".count)..<at])),
                  let day = LocalDay(String(target[target.index(after: at)...])) {
            userInfo = NotificationTarget.briefing(id: id, day: day).userInfo
        } else {
            emit(Reply(type: "error", message: "usage: notifications click briefing:<id>@<YYYY-MM-DD> | settings"))
            return
        }
        guard let notifier = model.notifier else { return }
        let started = ContinuousClock.now
        notifier.open(userInfo: userInfo)
        // 알림을 누르면 브리핑 탭은 비동기로 열린다. 열릴 때까지 기다린다.
        for _ in 0..<40 {
            if target == "settings" ? settingsWindow.visibleWindow != nil : briefingTab.feed.focus != nil && briefingPanel != nil {
                break
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        if target == "settings" {
            emit(WindowEvent(name: "settings", window: settingsWindow.visibleWindow))
        } else {
            if let window = briefingPanel {
                window.contentView?.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
            }
            emit(BriefingTabEvent(feed: briefingTab.feed, window: briefingPanel, elapsed: ContinuousClock.now - started))
        }
    }

    // MARK: 화면 저장

    private func snapshot(_ arguments: String) {
        let words = arguments.split(separator: " ", maxSplits: 1).map(String.init)
        guard words.count == 2, ["settings", "briefing", "panel", "onboarding", "sheet", "memory"].contains(words[0]) else {
            emit(Reply(type: "error", message: "usage: snapshot settings|briefing|panel|onboarding|sheet|memory <png path>"))
            return
        }
        let window: NSWindow? = switch words[0] {
        case "settings": settingsWindow.visibleWindow
        case "briefing": briefingPanel
        case "memory": memoryWindow.visibleWindow
        case "onboarding": onboardingWindow.visibleWindow
        case "sheet": settingsWindow.visibleSheet ?? onboardingWindow.visibleWindow?.attachedSheet
        default: panel.visibleWindow
        }
        guard let window else {
            emit(Reply(type: "error", message: "\(words[0]) is not open"))
            return
        }
        // 프레임 뷰는 제목 줄까지 그린다. 콘텐츠 뷰만으로는 제목이 없다.
        guard let view = window.contentView?.superview ?? window.contentView else {
            emit(Reply(type: "error", message: "\(words[0]) has no view"))
            return
        }
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            emit(Reply(type: "error", message: "cannot make a bitmap"))
            return
        }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        do {
            guard let png = bitmap.representation(using: .png, properties: [:]) else {
                emit(Reply(type: "error", message: "cannot encode PNG"))
                return
            }
            try png.write(to: URL(filePath: words[1]))
        } catch {
            emit(Reply(type: "error", message: "cannot write \(words[1]): \(error.localizedDescription)"))
            return
        }
        emit(SnapshotEvent(name: words[0], path: words[1], size: [bitmap.pixelsWide, bitmap.pixelsHigh]))
    }

    func emit(_ value: some Encodable) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        guard var line = try? encoder.encode(value) else { return }
        line.append(0x0A)
        FileHandle.standardOutput.write(line)
    }
}

/// `briefing state`가 받는 JSON. 상태마다 필요한 필드만 쓴다.
private struct BriefingStateInput: Decodable {
    let state: String
    var nextStart: Date?
    var lastChecked: Date?
    var nextFull: Date?
    var runAt: Date?
    var startedAt: Date?
    var at: Date?
    var count: Int?
    var title: String?
    var briefingId: UUID?
    var problem: String?
    var runner: RunnerName?
    var pending: Int?

    func state(timeZone: TimeZone) -> BriefingState? {
        switch state {
        case "off":
            return .off
        case "outsideHours":
            return .outsideHours(nextStart: nextStart)
        case "idle":
            return .idle(lastChecked: lastChecked, nextFull: nextFull)
        case "detected":
            guard let count, let runAt else { return nil }
            return .detected(count: count, runAt: runAt)
        case "running":
            guard let count, let startedAt else { return nil }
            return .running(count: count, startedAt: startedAt)
        case "unread":
            guard let count, let title, let at else { return nil }
            return .unread(UnreadBriefing(
                count: count,
                firstTitle: title,
                at: at,
                briefingID: briefingId,
                day: briefingId == nil ? nil : LocalDay(containing: at, in: timeZone)
            ))
        case "problem":
            let kind: BriefingProblem? = switch problem {
            case "runnerMissing": runner.map(BriefingProblem.runnerMissing)
            case "loginRequired": runner.map(BriefingProblem.loginRequired)
            case "timedOut": .timedOut
            case "doorayAuth": .doorayAuth
            case "runFailed": .runFailed
            default: nil
            }
            guard let kind else { return nil }
            return .problem(kind, pending: pending ?? 0)
        default:
            return nil
        }
    }
}

/// 카드의 제목이나 "원문"을 눌러 열 주소. 콘솔 실행에서는 실제로 열지 않는다.
private struct OpenedSourceEvent: Encodable {
    let type = "openedSource"
    let url: String
}

private struct NotifiedEvent: Encodable {
    struct Post: Encodable {
        let id: String
        let title: String
        let body: String
        let target: String?
        let error: String?
    }

    let type = "notified"
    let briefingId: UUID
    /// 알림을 보낸 뒤의 브리핑 상태 이름.
    let state: String
    let posts: [Post]

    init(briefingID: UUID, state: String, posts: [NotificationPost]) {
        briefingId = briefingID
        self.state = state
        self.posts = posts.map { post in
            Post(
                id: post.notification.id,
                title: post.notification.title,
                body: post.notification.body,
                target: targetName(post.notification.target),
                error: post.error
            )
        }
    }
}

private struct NotificationsEvent: Encodable {
    struct Item: Encodable {
        let id: String
        let title: String
        let body: String
        let date: Date
        let target: String?
    }

    let type = "notifications"
    /// notDetermined, denied, authorized, provisional, ephemeral.
    let authorization: String
    let requestError: String?
    let delivered: [Item]

    init(authorization: String, requestError: String?, delivered: [DeliveredNotification]) {
        self.authorization = authorization
        self.requestError = requestError
        self.delivered = delivered.map { item in
            Item(id: item.id, title: item.title, body: item.body, date: item.date, target: item.target.flatMap(targetName))
        }
    }
}

/// `briefing:<id>@<day>` 또는 `settings`.
private func targetName(_ target: NotificationTarget) -> String? {
    switch target {
    case .briefing(let id, let day): "briefing:\(id.uuidString)@\(day)"
    case .settings: "settings"
    }
}

/// 연결 탭의 메일 계정 상태. 주소와 비밀번호는 담지 않는다.
private struct MailLine: Encodable {
    let type = "mail"
    let hasAccount: Bool
    let enabled: Bool
    let active: Bool
    let status: String
    let checkedAt: Date?
    let checking: Bool
    let watcherReadsMail: Bool

    @MainActor
    init(_ mail: MailConnection, watcherReadsMail: Bool) {
        self.watcherReadsMail = watcherReadsMail
        hasAccount = mail.hasAccount
        enabled = mail.settings.enabled
        active = mail.isActive
        checking = mail.checking
        checkedAt = mail.status?.checkedAt
        status = switch mail.status {
        case nil: "unchecked"
        case .connected: "connected"
        case .authFailed: "authFailed"
        case .unreachable: "unreachable"
        case .failed: "failed"
        }
    }
}

struct Reply: Encodable {
    let type: String
    var message: String?
}

private struct BriefNowReply: Encodable {
    let type = "ok"
    let accepted: Bool
}

/// 감시기가 보낸 일 하나.
private struct WatchEventLine: Encodable {
    let type = "watchEvent"
    let event: String
    var at: Date?
    var count: Int?
    var runAt: Date?
    var nextStart: Date?
    var briefingId: UUID?
    var refs: [String]?
    var todos: Int?
    var handled: Int?
    var digests: Int?
    var kind: String?
    var slot: Date?
    var failure: String?
    var model: String?
    /// `progress`의 지금 단계와 번호: `slack 4/5`.
    var step: String?

    init(_ watchEvent: WatchEvent) {
        switch watchEvent {
        case .turnedOff:
            event = "turnedOff"
        case .outsideHours(let nextStart):
            event = "outsideHours"
            self.nextStart = nextStart
        case .waitingForFull:
            event = "waitingForFull"
        case .checked(let at):
            event = "checked"
            self.at = at
        case .detected(let count, let runAt):
            event = "detected"
            self.count = count
            self.runAt = runAt
        case .runStarted(let count, let at):
            event = "runStarted"
            self.count = count
            self.at = at
        case .fullStarted(let at, let slot):
            event = "fullStarted"
            self.at = at
            self.slot = slot
        case .delivered(let briefing):
            event = "delivered"
            kind = briefing.kind.rawValue
            at = briefing.createdAt
            briefingId = briefing.id
            todos = briefing.todos.count
            handled = briefing.handled.count
            digests = briefing.digests.count
            refs = briefing.todos.flatMap(\.refs).map(\.description)
        case .modelFellBack(let choice):
            event = "modelFellBack"
            model = BriefingEvent.describe(choice)
        case .runFailed(let failure, _, let pending):
            event = "failed"
            self.failure = String(describing: failure)
            count = pending
        case .doorayUnauthorized(let pending):
            event = "failed"
            failure = "doorayUnauthorized"
            count = pending
        case .progress(let progress):
            event = "progress"
            kind = progress.kind.rawValue
            at = progress.startedAt
            count = progress.items.first { $0.step == .slack }?.count
            step = "\(progress.items[progress.current].step.rawValue) \(progress.number)/\(progress.total)"
        case .runAbandoned:
            event = "runAbandoned"
        }
    }
}

private struct TickEvent: Encodable {
    let type = "tick"
    let at: Date
    /// 이 틱이 시작한 실행의 종류, `full` 또는 `realtime`.
    let started: [String]
    let watch: WatchSummary
}

/// `briefing watch`. 감시기의 상태와 커서 요약.
private struct WatchSummary: Encodable {
    struct Cursor: Encodable {
        let rooms: Int
        let chatCheckedAt: Date?
        let taskCheckedAt: Date?
        let slackCheckedAt: Date?

        init(_ cursor: BriefingCursor) {
            rooms = cursor.rooms.count
            chatCheckedAt = cursor.chatCheckedAt
            taskCheckedAt = cursor.taskCheckedAt
            slackCheckedAt = cursor.slackCheckedAt
        }
    }

    var type = "watch"
    /// idle, detected, running, failed. 감시기가 없으면 nil.
    let phase: String?
    /// 실행 중인 브리핑의 종류, `realtime` 또는 `full`.
    let running: String?
    /// 오늘 마지막 전체 브리핑이 끝난 시각.
    let lastFullAt: Date?
    /// 오늘 남은 다음 전체 브리핑 시각.
    let nextFull: Date?
    let pending: Int
    let inFlight: Int
    let runAt: Date?
    let lastRunEnd: Date?
    let failure: String?
    let bufferedMessages: Int
    let bufferedTasks: Int
    let taskPolledAt: Date?
    let live: Cursor?
    let saved: Cursor?
    /// 메뉴바·패널의 브리핑 상태 이름.
    let state: String

    @MainActor
    init(model: AppModel) {
        let watcher = model.watcher
        let machine = watcher?.machine
        phase = machine?.phase.name
        running = machine?.runningKind?.rawValue
        lastFullAt = watcher?.fullSchedule.lastRunAt
        nextFull = watcher?.nextFullRun(config: model.watchConfig)
        pending = machine?.pending.count ?? 0
        inFlight = machine?.inFlight.count ?? 0
        runAt = machine?.runAt
        lastRunEnd = machine?.lastRunEnd
        if case .failed(let failure, _) = machine?.phase {
            self.failure = String(describing: failure)
        } else {
            failure = nil
        }
        bufferedMessages = watcher?.bufferCounts.messages ?? 0
        bufferedTasks = watcher?.bufferCounts.tasks ?? 0
        taskPolledAt = watcher?.taskPolledAt
        live = watcher.map { Cursor($0.live) }
        saved = watcher.map { Cursor($0.saved) }
        state = model.briefingState.name
    }
}

private struct LoadedEvent: Encodable {
    let type = "loaded"
    let day: String
    let briefings: Int
    let actions: Int
}

private struct BriefingSettingsEvent: Encodable {
    let type = "briefingSettings"
    let briefing: BriefingPreferences
}

private struct RetentionEvent: Encodable {
    struct Pending: Encodable {
        let to: String
        let title: String
        /// 확인하면 지워지는 날짜, 오래된 순.
        let days: [String]
    }

    let type = "retention"
    /// 저장된 보관 기간.
    let retention: String
    let pending: Pending?
    let message: String?

    @MainActor
    init(retention: Retention, editor: RetentionEditor) {
        self.retention = retention.rawValue
        pending = editor.pending.map {
            Pending(to: $0.change.to.rawValue, title: $0.change.confirmationTitle, days: $0.days.map(\.description))
        }
        message = editor.message
    }
}

/// 처음 켜기 창. 로그인 상태는 화면 문구 그대로이고 구독 종류만 담는다.
/// 실행기별 Slack 상태. 실행기가 쓴 글은 담지 않는다(`failed`의 이유도 앱이 정한 글이다).
private struct SlackEvent: Encodable {
    struct Status: Encodable {
        let status: String
        var workspace: String?
        var channelCount: Int?
        var checkedAt: Date?
        var reason: String?
        var checking: Bool
    }

    let type = "slack"
    let statuses: [String: Status]

    @MainActor
    init(_ slack: SlackConnection) {
        var statuses: [String: Status] = [:]
        for runner in RunnerName.allCases {
            let checking = slack.checking.contains(runner)
            statuses[runner.rawValue] = switch slack.status(runner) {
            case nil:
                Status(status: "unchecked", checking: checking)
            case .connected(let workspace, let channels, let checkedAt):
                Status(status: "connected", workspace: workspace, channelCount: channels, checkedAt: checkedAt, checking: checking)
            case .needsAuth(let checkedAt):
                Status(status: "needsAuth", checkedAt: checkedAt, checking: checking)
            case .unsupported:
                Status(status: "unsupported", checking: checking)
            case .failed(let reason):
                Status(status: "failed", reason: reason, checking: checking)
            }
        }
        self.statuses = statuses
    }
}

private struct OnboardingEvent: Encodable {
    let type = "onboarding"
    let open: Bool
    let windowNumber: Int?
    let runner: String?
    let accounts: [String: String]
    let locked: Bool
    let canStart: Bool
    let legacyNote: String?
    /// 저장된 브리핑 탭의 값. "브리핑 시작" 뒤에 켜졌는지 확인한다.
    let enabled: Bool
    let onboarded: Bool

    @MainActor
    init(controller: OnboardingWindowController, model: AppModel) {
        let window = controller.visibleWindow
        let flow = controller.flow
        let accounts = controller.accounts
        open = window != nil
        windowNumber = window?.windowNumber
        runner = flow?.draft.realtime.runner.rawValue
        self.accounts = Dictionary(uniqueKeysWithValues: RunnerName.allCases.map {
            ($0.rawValue, BriefingText.loginStatus(accounts.status($0)))
        })
        locked = !accounts.hasLoggedInRunner
        canStart = flow?.canStart(accounts: accounts) ?? false
        legacyNote = flow?.legacyNote
        enabled = model.briefing.enabled
        onboarded = model.briefing.onboarded
    }
}

private struct SnapshotEvent: Encodable {
    let type = "snapshot"
    let name: String
    let path: String
    /// 픽셀 단위. Retina 화면에서는 포인트의 두 배.
    let size: [Int]
}

/// 드라이버가 보는 패널 브리핑 탭. 뷰가 배치하는 것과 같은 줄이다. `open`, `windowNumber`, `frame`은
/// 브리핑 탭을 보이는 패널 창의 것이다.
struct BriefingTabEvent: Encodable {
    struct Dates: Encodable {
        let title: String
        let previous: String?
        let next: String?
    }

    struct Card: Encodable {
        /// `kinds` 안의 위치.
        let row: Int
        let ref: String
        let title: String
        /// `open`, `done`, `notTodo` 중 하나.
        let state: String
        let due: String?
        let overdue: Bool
        let badge: String?
        let compact: Bool
        let actionable: Bool
        let links: [String]
    }

    struct Question: Encodable {
        let kind: String
        let name: String
        let title: String
        let fields: [String]
        let error: String?
    }

    struct Suggestion: Encodable {
        let text: String
        let saved: String?
        let error: String?
    }

    struct Progress: Encodable {
        struct Step: Encodable {
            let name: String
            let meta: String?
            /// done, now, waiting.
            let state: String
        }

        let label: String
        let title: String
        let detail: String
        let steps: [Step]
    }

    let type = "briefing"
    let day: String
    let open: Bool
    let windowNumber: Int?
    let frame: [Double]?
    let filter: String
    /// `on` 또는 `off`.
    let status: String
    let dateBar: Dates
    let kinds: [String]
    let cards: [Card]
    /// 대화 화면이 빈 상태로 끝나면 그 종류.
    let empty: String?
    let footer: String
    /// 아래 줄의 둘째 줄.
    let footerDetail: String?
    /// 아래 줄 단추: briefNow, briefNowDisabled, checkNow, openSettings.
    let footerButton: String
    /// "만드는 중" 메시지의 단계. 만드는 중이 아니면 nil.
    let progress: Progress?
    /// 아래 줄이 브리핑을 실행하지 못한 상태인지.
    let footerProblem: Bool
    let error: String?
    let elapsedMs: Double
    /// 탭이 스크롤해 보여 준 줄. 알림을 눌러 열었을 때만 있다.
    let focus: String?
    /// 확인 요청 버블. 보이는 순서.
    let questions: [Question]
    /// 판단 규칙 제안 버블.
    let suggestion: Suggestion?
    /// 전체 브리핑의 확인 범위 줄. 가장 최근에 펼친 전체 브리핑의 것.
    let coverage: [String]?
    /// 같은 전체 브리핑의 처리한 일 줄과 대화 요약이 여는 원문. 링크가 없는 줄은 null이다.
    let handledLinks: [String?]?
    let digestLinks: [String?]?

    @MainActor
    init(feed: BriefingFeed, window: NSWindow?, elapsed: Duration) {
        let rows = feed.rows
        day = feed.shownDay.description
        open = window != nil
        windowNumber = window?.windowNumber
        frame = window.map { [$0.frame.minX, $0.frame.minY, $0.frame.width, $0.frame.height] }
        filter = feed.options.filter.rawValue
        status = feed.status == .off ? "off" : "on"
        let bar = feed.dateBar
        dateBar = Dates(title: bar.title, previous: bar.previous?.description, next: bar.next?.description)
        kinds = rows.map(\.kind)
        cards = rows.enumerated().flatMap { index, row in
            row.cards.map { card in
                let state = switch card.state {
                case .open: "open"
                case .done: "done"
                case .notTodo: "notTodo"
                }
                return Card(
                    row: index,
                    ref: card.ref.description,
                    title: card.title,
                    state: state,
                    due: card.due,
                    overdue: card.isOverdue,
                    badge: card.badge.map { $0 == .new ? "new" : "reportedBefore" },
                    compact: card.isCompact,
                    actionable: card.isActionable,
                    links: card.links.map(\.url.absoluteString)
                )
            }
        }
        empty = if case .empty(let state) = rows.last { state.kind.rawValue } else { nil }
        let shownFooter = feed.tickingFooter
        footer = shownFooter.title
        footerDetail = shownFooter.detail
        footerButton = switch shownFooter.button {
        case .briefNow(let enabled): enabled ? "briefNow" : "briefNowDisabled"
        case .checkNow: "checkNow"
        case .openSettings: "openSettings"
        }
        progress = rows.lazy.compactMap { row -> Progress? in
            guard case .progress(let bubble) = row else { return nil }
            return Progress(
                label: bubble.label, title: bubble.title, detail: bubble.detail,
                steps: bubble.steps.map { Progress.Step(name: $0.name, meta: $0.meta, state: "\($0.state)") }
            )
        }.first
        footerProblem = shownFooter.isProblem
        error = feed.loadError
        focus = feed.focus?.rowID
        questions = rows.compactMap { row in
            guard case .question(let bubble) = row else { return nil }
            return Question(
                kind: bubble.topic.kind.rawValue, name: bubble.topic.name, title: bubble.title,
                fields: bubble.form.fields.map(\.field.rawValue), error: bubble.error
            )
        }
        suggestion = rows.lazy.compactMap { row -> Suggestion? in
            guard case .ruleSuggestion(let bubble) = row else { return nil }
            return Suggestion(text: bubble.text, saved: bubble.saved, error: bubble.error)
        }.first
        let lastFull = rows.compactMap { row -> FullBubble? in
            guard case .full(let bubble) = row else { return nil }
            return bubble
        }.last
        coverage = lastFull?.coverage
        handledLinks = lastFull?.handled.map { $0.link?.absoluteString }
        digestLinks = lastFull?.digests.map { $0.link?.absoluteString }
        let parts = elapsed.components
        elapsedMs = (Double(parts.seconds) * 1000 + Double(parts.attoseconds) / 1e15).rounded(toPlaces: 1)
    }
}

private extension Double {
    func rounded(toPlaces places: Int) -> Double {
        let scale = pow(10, Double(places))
        return (self * scale).rounded() / scale
    }
}

struct WindowEvent: Encodable {
    let type = "window"
    let name: String
    let windowNumber: Int?
    let frame: [Double]?

    @MainActor
    init(name: String, window: NSWindow?) {
        self.name = name
        windowNumber = window?.windowNumber
        frame = window.map { [$0.frame.minX, $0.frame.minY, $0.frame.width, $0.frame.height] }
    }
}

private struct WindowsEvent: Encodable {
    struct Window: Encodable {
        let kind: String
        let windowNumber: Int
        let titled: Bool
        let frame: [Double]
    }

    let type = "windows"
    let windows: [Window]

    @MainActor
    init() {
        windows = NSApp.windows.filter(\.isVisible).map { window in
            Window(
                kind: String(describing: Swift.type(of: window)),
                windowNumber: window.windowNumber,
                titled: window.styleMask.contains(.titled),
                frame: [window.frame.minX, window.frame.minY, window.frame.width, window.frame.height]
            )
        }
    }
}

private struct LoadState: Encodable {
    /// `loading`, `loaded`, `failed`, or nil when nothing was asked.
    let state: String?
    let error: String?

    init(_ load: AppModel.MilestoneLoad?) {
        switch load {
        case .loading: (state, error) = ("loading", nil)
        case .loaded: (state, error) = ("loaded", nil)
        case .failed(let failure): (state, error) = ("failed", failure.name)
        case nil: (state, error) = (nil, nil)
        }
    }
}

private struct ChoicesEvent: Encodable {
    struct Project: Encodable {
        let id: String
        let code: String
        let taskCount: Int
        let milestoneLoad: LoadState
        let milestones: [Item]
    }

    struct Item: Encodable {
        /// nil is "단계 없음".
        let id: String?
        let name: String
        let taskCount: Int
    }

    let type = "choices"
    let projects: [Project]

    @MainActor
    init(model: AppModel) {
        projects = model.filterChoices.map { project in
            Project(
                id: project.id,
                code: project.code,
                taskCount: project.taskCount,
                milestoneLoad: LoadState(model.milestoneLoads[project.id]),
                milestones: project.milestones.map { Item(id: $0.milestone?.id, name: $0.name, taskCount: $0.taskCount) }
            )
        }
    }
}

private struct MilestonesEvent: Encodable {
    struct Item: Encodable {
        let id: String
        let name: String
    }

    let type = "milestones"
    let projectId: String
    let load: LoadState
    /// What the client returned, in its order. Empty unless loaded.
    let milestones: [Item]

    init(projectID: String, load: AppModel.MilestoneLoad?) {
        projectId = projectID
        self.load = LoadState(load)
        if case .loaded(let loaded) = load {
            milestones = loaded.map { Item(id: $0.id, name: $0.name) }
        } else {
            milestones = []
        }
    }
}

private struct PanelEvent: Encodable {
    let type = "panel"
    let open: Bool
    /// 보이는 탭: `tasks` 또는 `briefing`.
    let tab: String
    let windowNumber: Int?
    /// Screen coordinates with the origin at the bottom left: x, y, width, height.
    let frame: [Double]?

    @MainActor
    init(_ panel: PanelController) {
        open = panel.isOpen
        tab = panel.shownTab.rawValue
        windowNumber = panel.windowNumber
        frame = panel.frame.map { [$0.minX, $0.minY, $0.width, $0.height] }
    }
}

/// What a driver can assert. It is built from the same pure values the UI renders, and it
/// has no field that could hold the token.
private struct DebugState: Encodable {
    struct MenuBar: Encodable {
        /// 업무 제목. 브리핑 표시는 `badge`에 따로 있다.
        let full: String
        let compact: String
        /// 브리핑 표시의 긴 글(`• 새 요청 2`, `!`). 없으면 nil.
        let badge: String?
        /// 지금 단계(`form`)에서 메뉴바에 보이는 글. 아이콘 옆의 글 그대로다.
        let text: String
        let symbol: String
        let form: String
        let onScreen: Bool
        /// The status item's frame in screen coordinates while it is on screen.
        let frame: [Double]?
    }

    struct Row: Encodable {
        let id: String
        let key: String
        let subject: String
        let detail: String
        let urgency: String
        let state: String
        /// 마감. 없으면 빠진다.
        let due: Date?
    }

    struct Next: Encodable {
        let id: String
        let subject: String
        let when: String
        let moreCount: Int
    }

    struct Update: Encodable {
        /// `unknown`, `upToDate` or `available`.
        let kind: String
        let current: String?
        let version: String?
        let downloadURL: URL?
        /// Whether any check has ended, a failed one included.
        let checked: Bool

        @MainActor
        init(model: AppModel) {
            switch model.update {
            case .unknown: kind = "unknown"
            case .upToDate: kind = "upToDate"
            case .available: kind = "available"
            }
            current = model.currentVersion?.description
            version = model.update.release?.version.description
            downloadURL = model.update.release?.downloadURL
            checked = model.lastUpdateCheckEnd != nil
        }
    }

    /// 메뉴바 제목과 브리핑 탭 아래 줄이 따르는 브리핑 상태. 업무 탭에는 브리핑 줄이 없다.
    struct BriefingLine: Encodable {
        /// `BriefingState.name`.
        let state: String

        @MainActor
        init(model: AppModel) {
            state = model.briefingState.name
        }
    }

    struct Edit: Encodable {
        /// confirmingDone, sending, finished, failed
        let kind: String
        let taskID: String
        let message: String?

        @MainActor
        init(_ edit: TaskEdit) {
            switch edit {
            case .confirmingDone(let task): (kind, taskID, message) = ("confirmingDone", task.id, nil)
            case .sending(let task, let action): (kind, taskID, message) = ("sending", task.id, Copy.editSending(task, action))
            case .finished(let outcome):
                let task = switch outcome {
                case .moved(_, let after): after
                case .restored(let task), .completed(let task): task
                }
                (kind, taskID, message) = ("finished", task.id, Copy.editOutcome(outcome, calendar: .current))
            case .failed(let task, let failure): (kind, taskID, message) = ("failed", task.id, Copy.editFailure(task, failure))
            }
        }
    }

    let type = "state"
    let kind: String
    /// The `DoorayError` name for `stale` and `failed`.
    let error: String?
    let now: Date
    let fetchedAt: Date?
    let menuBar: MenuBar
    let header: PanelModel.Header
    /// Every open task in contract order, in the shape of `expected.json`, filter or not.
    let agenda: [Row]
    /// The ids in `agenda` that the filter shows.
    let visibleIDs: [String]
    /// nil when no filter is on or there is no list.
    let hiddenCount: Int?
    let filter: TaskFilter
    /// 직접 숨긴 업무 가운데 필터를 통과한 수. 패널의 "직접 숨긴 업무 n건".
    let userHiddenCount: Int
    let display: TaskDisplay
    let todayRowIDs: [String]
    /// 패널의 "오래 밀린 업무" 묶음에 접힌 업무. 없으면 빈 배열이다.
    let staleRowIDs: [String]
    let staleTitle: String?
    /// 패널의 업무 고치기 카드. 없으면 빠진다.
    let edit: Edit?
    let next: Next?
    let footer: String?
    let panel: PanelEvent
    let syncing: Bool
    let canRefresh: Bool
    let update: Update
    let briefing: BriefingLine

    @MainActor
    init(model: AppModel, statusItem: StatusItemController, panel: PanelController) {
        let state = model.state
        syncing = model.isSyncing
        canRefresh = model.canRefresh
        update = Update(model: model)
        briefing = BriefingLine(model: model)
        let calendar = Calendar.current
        switch state {
        case .needsSetup: (kind, error) = ("needsSetup", nil)
        case .loading: (kind, error) = ("loading", nil)
        case .loaded: (kind, error) = ("loaded", nil)
        case .stale(_, let failure): (kind, error) = ("stale", failure.name)
        case .failed(let failure): (kind, error) = ("failed", failure.name)
        case .authFailed: (kind, error) = ("authFailed", nil)
        }
        now = model.now
        fetchedAt = state.snapshot?.fetchedAt

        let title = StatusItemController.title(of: model)
        menuBar = MenuBar(
            full: title.full,
            compact: title.compact,
            badge: title.badge?.full,
            text: statusItem.shownText,
            symbol: title.symbol.rawValue,
            form: statusItem.form.rawValue,
            onScreen: statusItem.placement == .onScreen,
            frame: statusItem.anchorWindow.map { [$0.frame.minX, $0.frame.minY, $0.frame.width, $0.frame.height] }
        )

        let content = PanelModel.make(
            state: state,
            filter: model.filter,
            display: model.display,
            unreadBriefings: model.unreadBriefingCount,
            now: model.now,
            calendar: calendar
        )
        header = content.header
        footer = content.footer
        hiddenCount = content.hiddenCount
        userHiddenCount = content.userHiddenCount
        filter = model.filter
        display = model.display
        edit = model.taskEdit.map { Edit($0) }
        if case .tasks(let today, let stale, let upcoming) = content.body {
            todayRowIDs = today.map(\.id)
            staleRowIDs = stale?.rows.map(\.id) ?? []
            staleTitle = stale?.title
            next = upcoming.map { Next(id: $0.task.id, subject: $0.subject, when: $0.when, moreCount: $0.moreCount) }
        } else {
            todayRowIDs = []
            staleRowIDs = []
            staleTitle = nil
            next = nil
        }
        let items = Agenda.items(state.snapshot?.tasks ?? [], now: model.now, calendar: calendar)
        agenda = items.map { item in
            Row(
                id: item.task.id,
                key: item.task.key,
                subject: item.task.subject,
                detail: Format.detail(item, now: model.now, calendar: calendar),
                urgency: item.urgency.name,
                state: item.task.state.rawValue,
                due: item.task.dueDate
            )
        }
        visibleIDs = items.filter { model.filter.admits($0.task) }.map(\.task.id)
        self.panel = PanelEvent(panel)
    }
}
#endif
