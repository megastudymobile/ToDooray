// Author: JunyoungJung · 2026-12-02
import Briefing
import Foundation

/// 메뉴바 제목과 브리핑 탭 아래 줄이 보여 주는 브리핑 상태. 무엇을 그릴지는 `TitleBadge.make`와
/// `TranscriptFooter.make`가 정하고, 이 값은 상태만 담는다.
enum BriefingState: Equatable, Sendable {
    /// 켜기 전이거나 설정에서 껐다.
    case off
    /// 퇴근 뒤나 근무일이 아닌 날. `nextStart`는 다음 업무 시작 시각.
    case outsideHours(nextStart: Date?)
    /// 새로 알릴 것이 없다.
    case idle(lastChecked: Date?, nextFull: Date?)
    /// 새 요청을 감지했고 대기 시간이 끝나면 `runAt`에 확인한다.
    case detected(count: Int, runAt: Date)
    /// AI가 할 일을 고르는 중. `count`는 실시간 브리핑이 확인하는 새 요청 수이고, 0이면 오늘 전체
    /// 브리핑이다.
    case running(count: Int, startedAt: Date)
    /// 아직 읽지 않은 브리핑이 있다. 메뉴바 제목이 바뀐다.
    case unread(UnreadBriefing)
    /// 브리핑을 멈추게 하는 실패가 이어지는 중. 메뉴바 제목이 바뀐다. `pending`은 대기 중인 요청 수.
    case problem(BriefingProblem, pending: Int)

    /// 디버그 콘솔이 출력하는 이름.
    var name: String {
        switch self {
        case .off: "off"
        case .outsideHours: "outsideHours"
        case .idle: "idle"
        case .detected: "detected"
        case .running: "running"
        case .unread: "unread"
        case .problem: "problem"
        }
    }
}

/// 읽지 않은 브리핑. 여러 번 쌓이면 개수는 더하고 나머지는 가장 최근 브리핑을 따른다.
struct UnreadBriefing: Equatable, Sendable {
    /// 읽지 않은 할 일의 수.
    var count: Int
    /// 가장 최근 브리핑의 첫 할 일 제목.
    var firstTitle: String
    /// 가장 최근 브리핑을 만든 시각.
    var at: Date
    /// 창을 열 때 스크롤할 브리핑. 콘솔에서 넣은 상태처럼 저장된 브리핑이 없으면 nil.
    var briefingID: UUID?
    /// 그 브리핑이 있는 날짜. 창이 이 날짜 파일을 연다.
    var day: LocalDay?
}

/// 브리핑을 멈추게 하는 문제. 와이어프레임 14번에서 점선 테두리인 것만 여기에 둔다. 브리핑이
/// 계속되는 문제(모델 대체 실행, Slack 인증, 메일 인증, 알림 권한, 일부만 읽음)는 상태를 바꾸지 않는다.
enum BriefingProblem: Equatable, Sendable {
    /// 실행 파일을 찾지 못했다.
    case runnerMissing(RunnerName)
    /// CLI에 로그인되어 있지 않다.
    case loginRequired(RunnerName)
    /// 10분 안에 끝나지 않아 중단했다.
    case timedOut
    /// Dooray 토큰이 틀렸거나 만료됐다.
    case doorayAuth
    /// 실행기가 오류로 끝났거나 답이 비었거나 스키마에 맞지 않았다.
    case runFailed

    var name: String {
        switch self {
        case .runnerMissing: "runnerMissing"
        case .loginRequired: "loginRequired"
        case .timedOut: "timedOut"
        case .doorayAuth: "doorayAuth"
        case .runFailed: "runFailed"
        }
    }

    /// 실행 실패를 상태로 바꾸는 표. 실패를 상태로 바꾸는 곳은 여기 하나다. 취소는 앱이 끝날 때만
    /// 생기므로 문제가 아니다.
    init?(_ failure: RunFailure, runner: RunnerName) {
        switch failure {
        case .notInstalled: self = .runnerMissing(runner)
        case .notLoggedIn: self = .loginRequired(runner)
        case .timedOut: self = .timedOut
        case .failed, .emptyAnswer, .invalidAnswer, .missingInstructions: self = .runFailed
        case .cancelled: return nil
        }
    }
}

/// 감시기(P7)가 상태를 바꾸려고 보내는 일.
enum BriefingEvent: Equatable, Sendable {
    case turnedOff
    case outsideHours(nextStart: Date?)
    /// 확인했지만 새 항목이 없다. 성공한 실행이므로 실패 연속을 끝낸다. 실시간 감시가 꺼져 있어
    /// 확인하지 않고 다음 전체 브리핑을 기다리면 `at`이 nil이다.
    case checked(at: Date?, nextFull: Date?)
    case detected(count: Int, runAt: Date)
    /// 실행을 시작했다. 오늘 전체 브리핑이면 `count`가 0이다.
    case runStarted(count: Int, at: Date)
    /// 만드는 중인 브리핑의 단계가 바뀌었다. 전체 브리핑은 수집을 시작할 때부터 온다.
    case progress(RunProgress)
    /// 전체 브리핑의 수집이 실패해 실행하지 않았다.
    case runAbandoned(nextFull: Date?)
    /// 실행이 브리핑을 냈다. 실시간 브리핑은 할 일이 있을 때만, 오늘 전체 브리핑은 언제나 알림을
    /// 보낸다. 할 일이 있으면 읽지 않음으로 표시한다.
    case delivered(Briefing, nextFull: Date?)
    case failed(BriefingProblem, pending: Int)
    /// 고른 모델로 시작하지 못해 기본 모델로 대신 실행했다. 브리핑은 나갔다.
    /// `model`은 `opus · medium`처럼 사용자가 고른 모델과 강도.
    case modelFellBack(model: String)
    /// 브리핑 탭을 열었거나 알림을 눌렀다.
    case unreadSeen
}

extension BriefingEvent {
    /// 감시기의 일을 상태의 일로. 바꿀 것이 없으면 nil. `nextFull`은 감시기가 아는 다음 전체 브리핑
    /// 시각이다(`Watcher.nextFullRun`).
    init?(_ event: WatchEvent, nextFull: Date? = nil) {
        switch event {
        case .turnedOff: self = .turnedOff
        case .outsideHours(let nextStart): self = .outsideHours(nextStart: nextStart)
        case .waitingForFull: self = .checked(at: nil, nextFull: nextFull)
        case .checked(let at): self = .checked(at: at, nextFull: nextFull)
        case .detected(let count, let runAt): self = .detected(count: count, runAt: runAt)
        case .runStarted(let count, let at): self = .runStarted(count: count, at: at)
        case .fullStarted(let at, _): self = .runStarted(count: 0, at: at)
        case .progress(let progress): self = .progress(progress)
        case .runAbandoned: self = .runAbandoned(nextFull: nextFull)
        case .delivered(let briefing): self = .delivered(briefing, nextFull: nextFull)
        case .modelFellBack(let choice): self = .modelFellBack(model: Self.describe(choice))
        case .runFailed(let failure, let runner, let pending):
            guard let problem = BriefingProblem(failure, runner: runner) else { return nil }
            self = .failed(problem, pending: pending)
        case .doorayUnauthorized(let pending): self = .failed(.doorayAuth, pending: pending)
        }
    }

    /// `opus · medium`. 비어 있는 쪽은 뺀다.
    static func describe(_ choice: ModelChoice) -> String {
        [choice.model, choice.effort.rawValue].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// 상태를 바꾼 결과로 보내야 하는 macOS 알림.
enum BriefingAlert: Equatable, Sendable {
    case briefing(Briefing)
    case problem(BriefingProblem, pending: Int)
    case modelFellBack(model: String)
}

/// 브리핑 상태의 리듀서. 일을 받아 상태를 바꾸고 보낼 알림을 돌려준다. 알림 규칙 두 가지를 여기서 지킨다.
///
/// - 실패 알림은 연속 실패의 첫 번째에만 보낸다. 성공(새 항목 없음 확인, 브리핑 도착), 업무 시간 끝,
///   끄기가 연속을 끝낸다. 메뉴바의 느낌표는 연속이 끝날 때까지 남는다.
/// - 모델 대체 실행 안내는 하루(사용자 시간대의 날짜)에 한 번만 보낸다.
///
/// 상태는 세 겹으로 계산한다: 문제가 있으면 문제, 없고 읽지 않은 브리핑이 있으면 그것, 둘 다 없으면
/// 바탕 상태(꺼짐, 업무 시간 밖, 평소, 감지, 확인 중). 그래서 실패나 업무 종료가 읽지 않은 표시를
/// 지우지 않고, 문제가 풀리면 읽지 않은 표시가 다시 보인다.
struct BriefingMonitor: Equatable, Sendable {
    private var background: BriefingState = .off
    /// 읽지 않은 브리핑. 문제 상태가 `state`에서 가려도 여기에는 남아 있다.
    private(set) var unread: UnreadBriefing?
    private var problem: ActiveProblem?
    private var fallbackNoticeDay: LocalDay?
    /// 만드는 중인 브리핑의 단계. 읽지 않은 브리핑이나 업무 시간 끝이 상태를 가려도 실행이 끝날
    /// 때까지 남아, 브리핑 탭의 "만드는 중" 메시지와 아래 줄이 읽는다.
    private(set) var progress: RunProgress?

    /// 패널 머리의 미확인 브리핑 수. 메뉴바의 "새 요청 n"과 같은 수이며, 문제 상태에서도 보인다.
    var unreadCount: Int { unread?.count ?? 0 }

    var state: BriefingState {
        if let problem { return .problem(problem.kind, pending: problem.pending) }
        if let unread { return .unread(unread) }
        return background
    }

    mutating func handle(_ event: BriefingEvent, now: Date, timeZone: TimeZone) -> [BriefingAlert] {
        switch event {
        case .turnedOff:
            background = .off
            unread = nil
            problem = nil
            // 꺼진 동안 끝난 실행은 알리지 않으므로 여기서 거둔다.
            progress = nil
            return []

        case .outsideHours(let nextStart):
            background = .outsideHours(nextStart: nextStart)
            problem = nil
            return []

        case .checked(let at, let nextFull):
            background = .idle(lastChecked: at, nextFull: nextFull)
            problem = nil
            return []

        case .detected(let count, let runAt):
            background = .detected(count: count, runAt: runAt)
            problem?.pending = count
            return []

        case .runStarted(let count, let at):
            background = .running(count: count, startedAt: at)
            return []

        case .progress(let value):
            progress = value
            background = .running(count: value.requestCount, startedAt: value.startedAt)
            return []

        case .runAbandoned(let nextFull):
            progress = nil
            if case .running = background { background = .idle(lastChecked: nil, nextFull: nextFull) }
            return []

        case .delivered(let briefing, let nextFull):
            background = .idle(lastChecked: briefing.createdAt, nextFull: nextFull)
            problem = nil
            progress = nil
            switch briefing.kind {
            case .realtime:
                guard let first = briefing.todos.first else { return [] }
                unread = UnreadBriefing(
                    count: (unread?.count ?? 0) + briefing.todos.count,
                    firstTitle: first.title,
                    at: briefing.createdAt,
                    briefingID: briefing.id,
                    day: LocalDay(containing: briefing.createdAt, in: timeZone)
                )
            case .full:
                // 전체 브리핑은 오늘 남은 할 일 전부라서 앞서 읽지 않은 실시간 할 일을 담고 있다. 개수를
                // 더하지 않고 이 브리핑의 개수로 바꾼다. 남은 할 일이 없으면 앞선 표시를 그대로 둔다.
                if let first = briefing.todos.first {
                    unread = UnreadBriefing(
                        count: briefing.todos.count,
                        firstTitle: first.title,
                        at: briefing.createdAt,
                        briefingID: briefing.id,
                        day: LocalDay(containing: briefing.createdAt, in: timeZone)
                    )
                }
            }
            return [.briefing(briefing)]

        case .failed(let kind, let pending):
            // Dooray 인증 실패는 실행 중에도 실시간 확인에서 올 수 있다. 실행이 멈추는 실패만 진행을 거둔다.
            // 전체 브리핑의 수집이 인증 실패로 멈추면 감시기가 `runAbandoned`를 따로 보낸다.
            if kind != .doorayAuth { progress = nil }
            let isFirstFailure = problem == nil
            problem = ActiveProblem(kind: kind, pending: pending)
            return isFirstFailure ? [.problem(kind, pending: pending)] : []

        case .modelFellBack(let model):
            let today = LocalDay(containing: now, in: timeZone)
            guard fallbackNoticeDay != today else { return [] }
            fallbackNoticeDay = today
            return [.modelFellBack(model: model)]

        case .unreadSeen:
            unread = nil
            return []
        }
    }

    /// 디버그 콘솔이 상태를 바로 넣을 때 쓴다. 문제 상태를 넣으면 실패 연속 중인 것으로 친다.
    mutating func force(_ state: BriefingState, progress: RunProgress? = nil) {
        problem = nil
        unread = nil
        self.progress = progress
        switch state {
        case .problem(let kind, let pending):
            problem = ActiveProblem(kind: kind, pending: pending)
        case .unread(let value):
            unread = value
        case .off, .outsideHours, .idle, .detected, .running:
            background = state
        }
    }

    private struct ActiveProblem: Equatable, Sendable {
        var kind: BriefingProblem
        var pending: Int
    }
}
