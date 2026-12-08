// Author: JunyoungJung · 2026-12-08
import DooraySync
import Foundation

/// 패널 목록을 보여 주는 방식의 사용자 설정. 필터(`TaskFilter`)는 프로젝트·단계 단위로 업무를
/// 빼지만, 이 설정은 업무 하나를 잠시 숨기거나 오래 밀린 업무를 접힌 묶음으로 내리고, 목록의 정렬을 정한다.
/// 숨기거나 접은 업무도 패널에 몇 건인지 늘 밝힌다.
struct TaskDisplay: Equatable, Codable {
    /// 마감이 이 일수보다 더 지난 업무를 "오래 밀린 업무"로 접는다. nil이면 접지 않는다.
    var staleAfterDays: Int? = TaskDisplay.defaultStaleAfterDays
    /// 사용자가 패널에서 숨긴 업무. 키는 업무 ID다.
    var hidden: [String: HiddenTask] = [:]
    /// 패널의 "오늘" 목록과 오래 밀린 업무 묶음의 정렬. 메뉴바 제목과 "다음" 줄은 늘 긴급한 순이다.
    var sort: TaskSort = .urgency

    static let defaultStaleAfterDays = 14
    /// 설정 창에서 고를 수 있는 일수. nil은 "접지 않음"이다.
    static let staleChoices: [Int?] = [nil, 7, 14, 30]

    /// 숨긴 업무 하나. 숨길 때의 마감을 함께 기억해서, 누가 마감을 바꾸면 숨김이 풀린다.
    struct HiddenTask: Equatable, Codable {
        /// 설정 창의 숨긴 목록에 보여 줄 업무 번호와 제목. 숨긴 뒤에 제목이 바뀌어도 판정에는 쓰지 않는다.
        var key: String
        var subject: String
        /// 숨길 때의 마감. 마감이 없던 업무는 nil이다.
        var dueDateWhenHidden: Date?
        /// 이 시각부터 다시 보인다. nil이면 마감이 바뀔 때까지 숨긴다.
        var until: Date?
    }

    /// 패널의 우클릭 메뉴에서 고르는 숨길 기간.
    enum HideOption: String, CaseIterable {
        case untilTomorrow
        case untilNextMonday
        case untilDueChanges

        var title: String {
            switch self {
            case .untilTomorrow: "내일까지 숨기기"
            case .untilNextMonday: "다음 주 월요일까지 숨기기"
            case .untilDueChanges: "마감이 바뀔 때까지 숨기기"
            }
        }

        /// 다시 보이는 시각. 내일 0시, 다음 주 월요일 0시, 또는 nil(마감이 바뀔 때까지).
        func until(now: Date, calendar: Calendar) -> Date? {
            let today = calendar.startOfDay(for: now)
            switch self {
            case .untilTomorrow:
                return calendar.date(byAdding: .day, value: 1, to: today)
            case .untilNextMonday:
                // 오늘이 월요일이어도 오늘이 아니라 다음 주 월요일이다.
                let monday = DateComponents(weekday: 2)
                return calendar.nextDate(after: today, matching: monday, matchingPolicy: .nextTime)
            case .untilDueChanges:
                return nil
            }
        }
    }

    init(staleAfterDays: Int? = TaskDisplay.defaultStaleAfterDays, hidden: [String: HiddenTask] = [:], sort: TaskSort = .urgency) {
        self.staleAfterDays = staleAfterDays
        self.hidden = hidden
        self.sort = sort
    }

    private enum CodingKeys: String, CodingKey { case staleAfterDays, hidden, sort }

    /// JSON은 nil인 `staleAfterDays`를 쓰지 않으므로, 키가 없으면 사용자가 고른 "접지 않음"이다.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        staleAfterDays = try container.decodeIfPresent(Int.self, forKey: .staleAfterDays)
        hidden = try container.decodeIfPresent([String: HiddenTask].self, forKey: .hidden) ?? [:]
        // 정렬이 생기기 전에 저장한 값이나 모르는 값은 기본 정렬이다.
        sort = (try? container.decodeIfPresent(TaskSort.self, forKey: .sort)) ?? .urgency
    }

    // MARK: 숨기기

    /// 숨김이 아직 유효한지. 마감이 바뀌었거나 다시 보일 시각이 지났으면 숨기지 않는다.
    func isHidden(_ task: DoorayTask, now: Date) -> Bool {
        guard let entry = hidden[task.id], entry.dueDateWhenHidden == task.dueDate else { return false }
        guard let until = entry.until else { return true }
        return now < until
    }

    /// 목록을 보일 업무와 숨긴 업무 수로 나눈다. 순서는 그대로 둔다.
    func apply(_ tasks: [DoorayTask], now: Date) -> (visible: [DoorayTask], hiddenCount: Int) {
        let visible = tasks.filter { !isHidden($0, now: now) }
        return (visible, tasks.count - visible.count)
    }

    mutating func hide(_ task: DoorayTask, _ option: HideOption, now: Date, calendar: Calendar) {
        hidden[task.id] = HiddenTask(
            key: task.key,
            subject: task.subject,
            dueDateWhenHidden: task.dueDate,
            until: option.until(now: now, calendar: calendar)
        )
    }

    mutating func unhide(_ taskID: String) {
        hidden[taskID] = nil
    }

    /// 동기화가 끝난 목록으로 더는 효력이 없는 숨김을 지운다. 완료되어 목록에서 사라진 업무, 다시 보일
    /// 시각이 지난 업무, 마감이 바뀐 업무다. 지우지 않으면 완료한 업무의 숨김이 끝없이 쌓인다.
    func pruned(openTasks: [DoorayTask], now: Date) -> TaskDisplay {
        let stillHidden = Set(openTasks.filter { isHidden($0, now: now) }.map(\.id))
        var next = self
        next.hidden = hidden.filter { stillHidden.contains($0.key) }
        return next
    }

    /// 지금 효력이 있는 숨김을 설정 창에 보여 줄 순서(다시 보일 시각이 이른 순, 그다음 업무 번호 순)로.
    func activeHidden(in openTasks: [DoorayTask], now: Date) -> [(id: String, task: HiddenTask)] {
        openTasks
            .filter { isHidden($0, now: now) }
            .compactMap { task in hidden[task.id].map { (id: task.id, task: $0) } }
            .sorted { a, b in
                switch (a.task.until, b.task.until) {
                case let (x?, y?) where x != y: return x < y
                case (.some, nil): return true
                case (nil, .some): return false
                default: return a.task.key.localizedStandardCompare(b.task.key) == .orderedAscending
                }
            }
    }

    // MARK: 오래 밀린 업무

    /// 마감 지남 가운데 마감일이 오늘보다 `staleAfterDays`일 넘게 앞선 업무. 시각은 보지 않고 날짜로만 센다.
    /// 기준이 14일이고 오늘이 12/8이면 11/24 마감은 남기고 11/23 마감부터 접는다.
    func isStale(_ item: AgendaItem, now: Date, calendar: Calendar) -> Bool {
        guard item.urgency == .overdue, let days = staleAfterDays, let due = item.task.dueDate,
              let boundary = calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: now))
        else { return false }
        return due < boundary
    }
}

/// 패널 목록의 정렬. 어느 정렬이든 같은 값끼리는 긴급한 순(`Agenda.items`의 순서)을 지킨다.
enum TaskSort: String, Codable, CaseIterable {
    /// 마감 지남 → 오늘 마감 → 내일 이후 마감 → 마감 없음, 그 안에서 마감이 이른 순. 기본값이다.
    /// 마감까지 같으면 우선순위가 높은 순, 그다음 최근에 바뀐 순이다(`Agenda.items`).
    case urgency
    /// 우선순위가 높은 순.
    case priority
    /// Dooray에서 최근에 바뀐 순.
    case recentlyUpdated
    /// 프로젝트 코드 순.
    case project

    var title: String {
        switch self {
        case .urgency: "긴급한 순"
        case .priority: "우선순위 높은 순"
        case .recentlyUpdated: "최근 바뀐 순"
        case .project: "프로젝트 순"
        }
    }

    /// `items`는 긴급한 순이어야 한다. 정렬 기준이 같은 업무는 그 순서를 그대로 둔다.
    func ordered(_ items: [AgendaItem]) -> [AgendaItem] {
        guard self != .urgency else { return items }
        return items.enumerated().sorted { a, b in
            let (x, y) = (a.element.task, b.element.task)
            switch self {
            case .urgency:
                break
            case .priority where x.priority != y.priority:
                return x.priority > y.priority
            case .recentlyUpdated where x.updatedAt != y.updatedAt:
                return x.updatedAt > y.updatedAt
            case .project where x.projectCode != y.projectCode:
                return x.projectCode.localizedStandardCompare(y.projectCode) == .orderedAscending
            default:
                break
            }
            return a.offset < b.offset
        }.map(\.element)
    }
}
