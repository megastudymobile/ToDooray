// Author: JunyoungJung · 2026-12-08
import DooraySync
import Foundation

/// 패널의 우클릭 메뉴로 Dooray 업무를 고치는 한 번의 흐름. 메뉴를 고르면 시작하고, 결과 카드를 닫거나
/// 패널을 다시 열면 끝난다. 한 번에 하나만 보낸다.
enum TaskEdit: Equatable {
    /// "완료로 바꾸기…": 패널 안에 확인 카드를 보여 준다.
    case confirmingDone(DoorayTask)
    /// Dooray에 보내는 중.
    case sending(DoorayTask, Action)
    case finished(Outcome)
    case failed(DoorayTask, Failure)

    enum Action: Equatable {
        case changeDue
        case undoDue
        case complete
    }

    enum Outcome: Equatable {
        /// 마감을 바꿨다. `before`의 마감으로 되돌릴 수 있다.
        case moved(before: DoorayTask, after: DoorayTask)
        /// 되돌리기가 끝났다. 다시 되돌리지는 않는다.
        case restored(DoorayTask)
        case completed(DoorayTask)
    }

    struct Failure: Error, Equatable {
        let action: Action
        let error: DoorayError
        /// 완료하기 전에 댓글은 남겼다.
        var commented = false
    }

    var isSending: Bool {
        if case .sending = self { true } else { false }
    }
}

/// "마감일 변경" 메뉴의 날짜들. 오늘을 기준으로 고른다. 밀린 업무를 옮기는 데 쓰므로 원래 마감에서 세지 않는다.
enum DuePreset: CaseIterable {
    case tomorrow
    case thisFriday
    case nextMonday
    case inAWeek

    /// 마감이 없던 업무에 마감을 줄 때의 시각.
    static let defaultHour = 18

    /// 고른 날의 0시. 금·토·일에는 "이번 주 금요일"이 없다.
    func day(now: Date, calendar: Calendar) -> Date? {
        let today = calendar.startOfDay(for: now)
        let weekday = calendar.component(.weekday, from: today)
        switch self {
        case .tomorrow:
            return calendar.date(byAdding: .day, value: 1, to: today)
        case .thisFriday:
            // 일요일이 1, 금요일이 6이다. 월~목에만 있다.
            guard (2...5).contains(weekday) else { return nil }
            return calendar.date(byAdding: .day, value: 6 - weekday, to: today)
        case .nextMonday:
            return calendar.nextDate(after: today, matching: DateComponents(weekday: 2), matchingPolicy: .nextTime)
        case .inAWeek:
            return calendar.date(byAdding: .day, value: 7, to: today)
        }
    }

    /// `day`에 원래 마감의 시각을 붙인다. 원래 마감이 없으면 18시다.
    static func dueDate(on day: Date, keepingTimeOf original: Date?, calendar: Calendar) -> Date {
        var time = DateComponents(hour: defaultHour, minute: 0, second: 0)
        if let original {
            time = calendar.dateComponents([.hour, .minute, .second], from: original)
        }
        return calendar.date(
            bySettingHour: time.hour ?? defaultHour,
            minute: time.minute ?? 0,
            second: time.second ?? 0,
            of: day
        ) ?? day
    }

    /// 메뉴에 보일 프리셋과 그 날짜의 새 마감. 고를 수 없는 프리셋은 뺀다.
    static func choices(for task: DoorayTask, now: Date, calendar: Calendar) -> [(preset: DuePreset, due: Date)] {
        allCases.compactMap { preset in
            preset.day(now: now, calendar: calendar).map {
                (preset, dueDate(on: $0, keepingTimeOf: task.dueDate, calendar: calendar))
            }
        }
    }

    /// 날짜 고르기 알럿이 처음 가리키는 마감. 아직 지나지 않은 마감은 그대로, 아니면 내일이다.
    static func initialPick(for task: DoorayTask, now: Date, calendar: Calendar) -> Date {
        if let due = task.dueDate, due > now { return due }
        let tomorrow = DuePreset.tomorrow.day(now: now, calendar: calendar) ?? now
        return dueDate(on: tomorrow, keepingTimeOf: task.dueDate, calendar: calendar)
    }
}
