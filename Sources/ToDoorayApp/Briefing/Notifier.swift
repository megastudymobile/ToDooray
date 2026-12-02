// Author: JunyoungJung · 2026-12-02
import Briefing
import Foundation
import UserNotifications

// MARK: - 알림 내용

/// 알림을 눌렀을 때 열 곳.
enum NotificationTarget: Equatable, Sendable {
    /// 브리핑 창을 그 날짜로 열고 그 브리핑으로 스크롤한다.
    case briefing(id: UUID, day: LocalDay)
    /// 설정 창을 연다. 문제와 모델 대체 안내는 설정에서 고친다.
    case settings

    private enum Key {
        static let target = "target"
        static let briefingID = "briefingID"
        static let day = "day"
    }

    /// 알림의 `userInfo`에 넣는 값. 문자열만 담아 앱이 다시 켜져도 읽힌다.
    var userInfo: [String: String] {
        switch self {
        case .briefing(let id, let day):
            [Key.target: "briefing", Key.briefingID: id.uuidString, Key.day: day.description]
        case .settings:
            [Key.target: "settings"]
        }
    }

    /// 다른 앱이나 예전 버전이 남긴 알림처럼 읽을 수 없는 값이면 nil.
    init?(userInfo: [AnyHashable: Any]) {
        switch userInfo[Key.target] as? String {
        case "briefing":
            guard let id = (userInfo[Key.briefingID] as? String).flatMap(UUID.init(uuidString:)),
                  let day = (userInfo[Key.day] as? String).flatMap(LocalDay.init) else { return nil }
            self = .briefing(id: id, day: day)
        case "settings":
            self = .settings
        default:
            return nil
        }
    }
}

/// macOS 알림 한 건. `BriefingAlert`에서 순수 함수로 만든다.
struct BriefingNotification: Equatable, Sendable {
    /// 같은 식별자의 알림은 알림 센터에서 하나로 바뀐다.
    var id: String
    var title: String
    var body: String
    var target: NotificationTarget

    static func make(_ alert: BriefingAlert, style: NotifyStyle, timeZone: TimeZone) -> BriefingNotification {
        switch alert {
        case .briefing(let briefing):
            return BriefingNotification(
                id: "briefing-\(briefing.id.uuidString)",
                title: NotificationCopy.briefingTitle(briefing.kind),
                body: NotificationCopy.briefingBody(briefing, style: style),
                target: .briefing(id: briefing.id, day: LocalDay(containing: briefing.createdAt, in: timeZone))
            )
        case .problem(let problem, let pending):
            return BriefingNotification(
                id: "problem-\(problem.name)",
                title: NotificationCopy.problemTitle(problem),
                body: NotificationCopy.problemBody(problem, pending: pending),
                target: .settings
            )
        case .modelFellBack(let model):
            return BriefingNotification(
                id: "fallback",
                title: NotificationCopy.fallbackTitle,
                body: NotificationCopy.fallbackBody(model: model),
                target: .settings
            )
        }
    }
}

/// 알림 문구. 와이어프레임 1번(알림 두 방식)과 14번(문제 상태)을 따른다.
enum NotificationCopy {
    static func briefingTitle(_ kind: Briefing.Kind) -> String {
        switch kind {
        case .realtime: "실시간 브리핑"
        case .full: "오늘 전체 브리핑"
        }
    }

    /// 요약: `새 할 일 2건: 업무 · 결제 오류 재현 결과 공유`. 건수만: `새 요청 2건을 감지했습니다.`
    /// 오늘 전체 브리핑은 두 방식 모두 `미처리 2건 · 처리 1건`이다.
    static func briefingBody(_ briefing: Briefing, style: NotifyStyle) -> String {
        let count = briefing.todos.count
        if briefing.kind == .full {
            return "미처리 \(count)건 · 처리 \(briefing.handled.count)건"
        }
        switch style {
        case .count:
            return "새 요청 \(count)건을 감지했습니다."
        case .summary:
            guard let first = briefing.todos.first else { return "새 할 일 없음" }
            return "새 할 일 \(count)건: \(BriefingCopy.sourceName(first.id.source)) · \(first.title)"
        }
    }

    static func problemTitle(_ problem: BriefingProblem) -> String {
        switch problem {
        case .runnerMissing(let runner): "\(Copy.runnerName(runner)) · 설치되지 않음"
        case .loginRequired(let runner): "\(Copy.runnerName(runner)) · 로그인 필요"
        case .timedOut: "브리핑을 중단했습니다"
        case .doorayAuth: "Dooray에 연결하지 못했습니다"
        case .runFailed: "브리핑을 실행하지 못했습니다"
        }
    }

    static func problemBody(_ problem: BriefingProblem, pending: Int) -> String {
        switch problem {
        case .runnerMissing(let runner):
            "\(runner.rawValue) 실행 파일을 찾지 못했습니다"
        case .loginRequired:
            pending > 0 ? "대기 중인 요청 \(pending)건은 로그인 뒤에 다시 확인합니다" : "로그인 뒤에 브리핑을 다시 시작합니다"
        case .timedOut:
            "10분 안에 끝나지 않았습니다. 대기 중인 요청은 5분 뒤에 다시 확인합니다"
        case .doorayAuth:
            "업무 목록과 브리핑이 모두 멈춥니다"
        case .runFailed:
            pending > 0 ? "대기 중인 요청 \(pending)건은 대기 시간이 지나면 다시 확인합니다" : "다음 새 요청 때 다시 실행합니다"
        }
    }

    static let fallbackTitle = "기본 모델로 대신 실행했습니다"
    static func fallbackBody(model: String) -> String {
        "고른 모델(\(model))로 시작하지 못했습니다. 브리핑은 나갔습니다"
    }
}

// MARK: - 알림 센터

/// macOS 알림 권한 상태.
enum NotificationAuthorization: String, Sendable {
    case notDetermined, denied, authorized, provisional, ephemeral
}

/// 알림 센터에 쌓여 있는 알림 한 건.
struct DeliveredNotification: Equatable, Sendable {
    var id: String
    var title: String
    var body: String
    var date: Date
    var target: NotificationTarget?
}

/// `UNUserNotificationCenter` 가운데 앱이 쓰는 부분. 단위 테스트는 가짜를 넣는다. 실제 센터는 앱
/// 번들이 없는 프로세스(`swift test`)에서 만들면 멈추기 때문이다.
@MainActor
protocol NotificationCenterClient: AnyObject {
    func authorization() async -> NotificationAuthorization
    /// 사용자에게 권한 대화상자를 보여 준다. 이미 정했으면 대화상자 없이 그 결과를 돌려준다.
    func requestAuthorization() async throws -> Bool
    func add(_ notification: BriefingNotification) async throws
    func delivered() async -> [DeliveredNotification]
}

/// 실제 macOS 알림 센터.
@MainActor
final class SystemNotificationCenter: NotificationCenterClient {
    private let center = UNUserNotificationCenter.current()

    func authorization() async -> NotificationAuthorization {
        switch await center.notificationSettings().authorizationStatus {
        case .notDetermined: .notDetermined
        case .denied: .denied
        case .authorized: .authorized
        case .provisional: .provisional
        case .ephemeral: .ephemeral
        @unknown default: .denied
        }
    }

    func requestAuthorization() async throws -> Bool {
        try await center.requestAuthorization(options: [.alert, .sound])
    }

    func add(_ notification: BriefingNotification) async throws {
        let content = UNMutableNotificationContent()
        content.title = notification.title
        content.body = notification.body
        content.userInfo = notification.target.userInfo
        content.threadIdentifier = "briefing"
        content.sound = .default
        try await center.add(UNNotificationRequest(identifier: notification.id, content: content, trigger: nil))
    }

    func delivered() async -> [DeliveredNotification] {
        await center.deliveredNotifications().map { notification in
            let content = notification.request.content
            return DeliveredNotification(
                id: notification.request.identifier,
                title: content.title,
                body: content.body,
                date: notification.date,
                target: NotificationTarget(userInfo: content.userInfo)
            )
        }
    }

    func becomeDelegate(_ delegate: any UNUserNotificationCenterDelegate) {
        center.delegate = delegate
    }
}

// MARK: - 알림 보내기

/// 브리핑 알림을 보내고, 알림을 누르면 `onOpen`으로 열 곳을 알린다. 권한은 `requestAuthorization()`을
/// 부를 때만 요청한다. 브리핑을 켜는 화면(P8)이 부른다.
@MainActor
final class Notifier: NSObject {
    private let center: any NotificationCenterClient
    private let timeZone: TimeZone

    /// 사용자가 알림을 눌렀다.
    var onOpen: ((NotificationTarget) -> Void)?

    init(center: any NotificationCenterClient, timeZone: TimeZone = .current) {
        self.center = center
        self.timeZone = timeZone
    }

    /// 실제 알림 센터를 쓰고, 앱이 앞에 있을 때도 배너가 뜨도록 센터의 delegate가 된다.
    static func system() -> Notifier {
        let center = SystemNotificationCenter()
        let notifier = Notifier(center: center)
        center.becomeDelegate(notifier)
        return notifier
    }

    func authorization() async -> NotificationAuthorization {
        await center.authorization()
    }

    func requestAuthorization() async throws -> Bool {
        try await center.requestAuthorization()
    }

    func delivered() async -> [DeliveredNotification] {
        await center.delivered()
    }

    /// 알림 한 건을 보낸다. 권한이 없으면 실패를 돌려줄 뿐 다른 일은 하지 않는다. 브리핑은 창과
    /// 메뉴바에 그대로 남는다.
    func post(_ alert: BriefingAlert, style: NotifyStyle) async -> NotificationPost {
        let notification = BriefingNotification.make(alert, style: style, timeZone: timeZone)
        do {
            try await center.add(notification)
            return NotificationPost(notification: notification, error: nil)
        } catch {
            return NotificationPost(notification: notification, error: error.localizedDescription)
        }
    }

    /// 사용자가 누른 알림의 `userInfo`. 읽을 수 없는 알림은 무시한다.
    func open(userInfo: [AnyHashable: Any]) {
        guard let target = NotificationTarget(userInfo: userInfo) else { return }
        onOpen?(target)
    }
}

/// 알림 한 건을 보낸 결과.
struct NotificationPost: Equatable, Sendable {
    var notification: BriefingNotification
    /// 보내지 못한 이유. 보냈으면 nil.
    var error: String?
}

extension Notifier: UNUserNotificationCenterDelegate {
    /// 메뉴바 앱은 창을 열면 앞에 있는 앱이 된다. 그때도 배너를 보여 준다.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        // userInfo는 Sendable이 아니므로 문자열만 꺼내 주 스레드로 넘긴다.
        let info = response.notification.request.content.userInfo
        let strings = info.reduce(into: [String: String]()) { result, pair in
            if let key = pair.key as? String, let value = pair.value as? String { result[key] = value }
        }
        await MainActor.run {
            self.open(userInfo: strings)
        }
    }
}
