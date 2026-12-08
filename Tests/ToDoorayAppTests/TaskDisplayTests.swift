// Author: JunyoungJung · 2026-12-08
import DooraySync
import Foundation
import Testing
@testable import ToDoorayApp

// `noon`은 2026-11-19(목) 12:00 서울이다.

@Suite struct TaskDisplayHideTests {
    @Test func eachOptionReappearsAtItsOwnMidnight() {
        #expect(TaskDisplay.HideOption.untilTomorrow.until(now: noon, calendar: seoul) == at("2026-11-20T00:00:00+09:00"))
        #expect(TaskDisplay.HideOption.untilNextMonday.until(now: noon, calendar: seoul) == at("2026-11-23T00:00:00+09:00"))
        #expect(TaskDisplay.HideOption.untilDueChanges.until(now: noon, calendar: seoul) == nil)
    }

    @Test func onAMondayNextMondayIsAWeekLater() {
        let monday = at("2026-11-23T10:00:00+09:00")
        #expect(TaskDisplay.HideOption.untilNextMonday.until(now: monday, calendar: seoul) == at("2026-11-30T00:00:00+09:00"))
    }

    @Test func aTaskHiddenUntilTomorrowComesBackAtMidnight() {
        let late = task("1", due: "2026-11-10T18:00:00+09:00")
        var display = TaskDisplay()
        display.hide(late, .untilTomorrow, now: noon, calendar: seoul)
        #expect(display.isHidden(late, now: at("2026-11-19T23:59:00+09:00")))
        #expect(!display.isHidden(late, now: at("2026-11-20T00:00:00+09:00")))
    }

    @Test func aNewDueDateBringsTheTaskBack() {
        var display = TaskDisplay()
        display.hide(task("1", due: "2026-11-10T18:00:00+09:00"), .untilDueChanges, now: noon, calendar: seoul)
        #expect(display.isHidden(task("1", due: "2026-11-10T18:00:00+09:00"), now: noon))
        #expect(!display.isHidden(task("1", due: "2026-11-30T18:00:00+09:00"), now: noon))
        // 마감이 없던 업무에 마감이 생겨도 다시 보인다.
        display.hide(task("2"), .untilDueChanges, now: noon, calendar: seoul)
        #expect(display.isHidden(task("2"), now: noon))
        #expect(!display.isHidden(task("2", due: "2026-11-30T18:00:00+09:00"), now: noon))
    }

    @Test func applyKeepsOrderAndCountsTheHidden() {
        let tasks = [task("1"), task("2"), task("3")]
        var display = TaskDisplay()
        display.hide(tasks[1], .untilDueChanges, now: noon, calendar: seoul)
        let result = display.apply(tasks, now: noon)
        #expect(result.visible.map(\.id) == ["1", "3"])
        #expect(result.hiddenCount == 1)
    }

    @Test func pruningDropsWhatNoLongerHides() {
        var display = TaskDisplay()
        display.hide(task("closed"), .untilDueChanges, now: noon, calendar: seoul)
        display.hide(task("expired"), .untilTomorrow, now: noon, calendar: seoul)
        display.hide(task("moved", due: "2026-11-10T18:00:00+09:00"), .untilDueChanges, now: noon, calendar: seoul)
        display.hide(task("kept"), .untilNextMonday, now: noon, calendar: seoul)

        let open = [task("expired"), task("moved", due: "2026-11-30T18:00:00+09:00"), task("kept")]
        let pruned = display.pruned(openTasks: open, now: at("2026-11-20T09:00:00+09:00"))
        #expect(Set(pruned.hidden.keys) == ["kept"])
        #expect(pruned.staleAfterDays == display.staleAfterDays)
    }

    @Test func theHiddenListShowsTheEarliestReturnFirst() {
        let tasks = [task("1"), task("2"), task("3")]
        var display = TaskDisplay()
        display.hide(tasks[0], .untilDueChanges, now: noon, calendar: seoul)
        display.hide(tasks[1], .untilNextMonday, now: noon, calendar: seoul)
        display.hide(tasks[2], .untilTomorrow, now: noon, calendar: seoul)
        #expect(display.activeHidden(in: tasks, now: noon).map(\.id) == ["3", "2", "1"])
    }

    @Test func hiddenListWordsTheReturnDay() {
        #expect(Copy.hiddenUntil(nil, now: noon, calendar: seoul) == "마감이 바뀔 때까지")
        #expect(Copy.hiddenUntil(at("2026-11-20T00:00:00+09:00"), now: noon, calendar: seoul) == "내일부터 다시 보임")
        #expect(Copy.hiddenUntil(at("2026-11-23T00:00:00+09:00"), now: noon, calendar: seoul) == "11월 23일 (월)부터 다시 보임")
    }
}

@Suite struct TaskDisplayStaleTests {
    private let december8 = at("2026-12-08T12:00:00+09:00")

    private func isStale(_ due: String?, days: Int? = 14) -> Bool {
        let item = Agenda.items([task("1", due: due)], now: december8, calendar: seoul)[0]
        return TaskDisplay(staleAfterDays: days).isStale(item, now: december8, calendar: seoul)
    }

    @Test func countsWholeDaysBeforeToday() {
        #expect(!isStale("2026-11-24T09:00:00+09:00"))
        #expect(isStale("2026-11-23T23:59:00+09:00"))
        #expect(!isStale("2026-12-01T09:00:00+09:00", days: 7))
        #expect(isStale("2026-11-30T09:00:00+09:00", days: 7))
    }

    @Test func onlyOverdueTasksFoldAndOffFoldsNothing() {
        #expect(!isStale(nil))
        #expect(!isStale("2026-12-08T18:00:00+09:00"))
        #expect(!isStale("2026-10-01T09:00:00+09:00", days: nil))
    }
}

@Suite struct TaskDisplayCodingTests {
    @Test func anEmptyObjectMeansFoldingOffAndNothingHidden() throws {
        let display = try JSONDecoder().decode(TaskDisplay.self, from: Data("{}".utf8))
        #expect(display == TaskDisplay(staleAfterDays: nil, hidden: [:]))
    }

    @Test func roundTripsHiddenTasks() throws {
        var display = TaskDisplay(staleAfterDays: 7)
        display.hide(task("1", due: "2026-11-10T18:00:00+09:00"), .untilTomorrow, now: noon, calendar: seoul)
        let data = try JSONEncoder().encode(display)
        #expect(try JSONDecoder().decode(TaskDisplay.self, from: data) == display)
    }

    @Test func theDefaultFoldsAfterTwoWeeks() {
        #expect(TaskDisplay().staleAfterDays == 14)
        #expect(TaskDisplay().hidden.isEmpty)
    }
}

@Suite struct TaskSortTests {
    private func items(_ tasks: [DoorayTask]) -> [AgendaItem] {
        Agenda.items(tasks, now: noon, calendar: seoul)
    }

    private let tasks = [
        task("1", project: ("102", "OPS"), due: "2026-11-18T18:00:00+09:00", priority: .low, updated: "2026-11-01T10:00:00+09:00"),
        task("2", project: ("101", "FE"), due: "2026-11-19T18:00:00+09:00", priority: .highest, updated: "2026-11-02T10:00:00+09:00"),
        task("3", project: ("103", "APP"), priority: .high, updated: "2026-11-18T10:00:00+09:00"),
        task("4", project: ("101", "FE"), priority: .highest, updated: "2026-11-03T10:00:00+09:00"),
    ]

    @Test func urgencyKeepsTheContractOrder() {
        #expect(TaskSort.urgency.ordered(items(tasks)).map(\.id) == ["1", "2", "4", "3"])
    }

    @Test func eachSortBreaksTiesByUrgency() {
        #expect(TaskSort.priority.ordered(items(tasks)).map(\.id) == ["2", "4", "3", "1"])
        #expect(TaskSort.recentlyUpdated.ordered(items(tasks)).map(\.id) == ["3", "4", "2", "1"])
        #expect(TaskSort.project.ordered(items(tasks)).map(\.id) == ["3", "2", "4", "1"])
    }

    @Test func thePanelSortsTodayButNotTheNextLine() {
        let upcoming = task("5", due: "2026-11-25T18:00:00+09:00", priority: .highest)
        let state = AppState.loaded(Snapshot(tasks: tasks + [upcoming], projects: [], fetchedAt: noon))
        let model = PanelModel.make(state: state, filter: .showAll, display: TaskDisplay(sort: .priority), unreadBriefings: nil, now: noon, calendar: seoul)
        guard case .tasks(let today, _, let next) = model.body else {
            Issue.record("expected tasks")
            return
        }
        #expect(today.map(\.id) == ["2", "4", "3", "1"])
        #expect(next?.task.id == "5")
        // 메뉴바 제목은 정렬과 상관없이 오늘 마감인 업무를 보인다.
        let title = StatusTitle.make(state: state, filter: .showAll, display: TaskDisplay(sort: .recentlyUpdated), now: noon, calendar: seoul)
        #expect(title.full == "업무")
    }

    @Test func aSavedDisplayWithoutASortUsesUrgency() throws {
        let old = try JSONDecoder().decode(TaskDisplay.self, from: Data(#"{"staleAfterDays":14}"#.utf8))
        #expect(old.sort == .urgency)
        let unknown = try JSONDecoder().decode(TaskDisplay.self, from: Data(#"{"sort":"alphabetical"}"#.utf8))
        #expect(unknown.sort == .urgency)
        let saved = try JSONDecoder().decode(TaskDisplay.self, from: JSONEncoder().encode(TaskDisplay(sort: .project)))
        #expect(saved.sort == .project)
    }
}
