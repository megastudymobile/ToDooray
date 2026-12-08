// Author: JunyoungJung · 2026-12-08
@testable import DooraySync
import Foundation
import Testing
@testable import ToDoorayApp

// `noon`은 2026-11-19(목) 12:00 서울이다.

@Suite struct DuePresetTests {
    @Test func eachPresetCountsFromToday() {
        #expect(DuePreset.tomorrow.day(now: noon, calendar: seoul) == at("2026-11-20T00:00:00+09:00"))
        #expect(DuePreset.thisFriday.day(now: noon, calendar: seoul) == at("2026-11-20T00:00:00+09:00"))
        #expect(DuePreset.nextMonday.day(now: noon, calendar: seoul) == at("2026-11-23T00:00:00+09:00"))
        #expect(DuePreset.inAWeek.day(now: noon, calendar: seoul) == at("2026-11-26T00:00:00+09:00"))
    }

    @Test func thisFridayIsOfferedOnlyFromMondayToThursday() {
        #expect(DuePreset.thisFriday.day(now: at("2026-11-16T09:00:00+09:00"), calendar: seoul) == at("2026-11-20T00:00:00+09:00"))
        for day in ["2026-11-20", "2026-11-21", "2026-11-22"] {
            #expect(DuePreset.thisFriday.day(now: at("\(day)T09:00:00+09:00"), calendar: seoul) == nil)
        }
        let friday = DuePreset.choices(for: task("1"), now: at("2026-11-20T09:00:00+09:00"), calendar: seoul)
        #expect(friday.map(\.preset) == [.tomorrow, .nextMonday, .inAWeek])
    }

    @Test func onAMondayNextMondayIsAWeekLater() {
        #expect(DuePreset.nextMonday.day(now: at("2026-11-23T09:00:00+09:00"), calendar: seoul) == at("2026-11-30T00:00:00+09:00"))
    }

    @Test func theNewDueKeepsTheOriginalTimeOrUsesSixPM() {
        let day = at("2026-11-20T00:00:00+09:00")
        #expect(DuePreset.dueDate(on: day, keepingTimeOf: at("2026-11-10T09:30:00+09:00"), calendar: seoul) == at("2026-11-20T09:30:00+09:00"))
        // 날짜만 있는 마감은 23:59:59로 온다. 그 시각을 그대로 둔다.
        #expect(DuePreset.dueDate(on: day, keepingTimeOf: at("2026-11-10T23:59:59+09:00"), calendar: seoul) == at("2026-11-20T23:59:59+09:00"))
        #expect(DuePreset.dueDate(on: day, keepingTimeOf: nil, calendar: seoul) == at("2026-11-20T18:00:00+09:00"))
    }

    @Test func thePickerStartsAtAFutureDueOrTomorrow() {
        #expect(DuePreset.initialPick(for: task("1", due: "2026-11-25T10:00:00+09:00"), now: noon, calendar: seoul) == at("2026-11-25T10:00:00+09:00"))
        #expect(DuePreset.initialPick(for: task("1", due: "2026-11-10T10:00:00+09:00"), now: noon, calendar: seoul) == at("2026-11-20T10:00:00+09:00"))
        #expect(DuePreset.initialPick(for: task("1"), now: noon, calendar: seoul) == at("2026-11-20T18:00:00+09:00"))
    }
}

@Suite struct MonthGridTests {
    @Test func aMonthStartsOnItsFirstSundayRowAndFillsSixWeeks() {
        // 2026-11-01은 일요일이다.
        let november = MonthGrid.days(showing: noon, calendar: seoul)
        #expect(november.count == 42)
        #expect(november.first == at("2026-11-01T00:00:00+09:00"))
        #expect(november.last == at("2026-12-12T00:00:00+09:00"))
    }

    @Test func leadingDaysComeFromThePreviousMonth() {
        // 2026-12-01은 화요일이므로 11월 29일(일)부터 그린다.
        let december = MonthGrid.days(showing: at("2026-12-15T09:00:00+09:00"), calendar: seoul)
        #expect(december.first == at("2026-11-29T00:00:00+09:00"))
        #expect(december[2] == at("2026-12-01T00:00:00+09:00"))
        #expect(Format.yearMonth(at("2026-12-15T09:00:00+09:00"), seoul) == "2026년 12월")
    }
}

@Suite struct TaskEditCopyTests {
    private let late = task("1203", project: ("101", "FE"), due: "2026-11-10T18:00:00+09:00")

    @Test func menuNamesTheDate() {
        #expect(Copy.duePreset(.tomorrow, due: at("2026-11-20T18:00:00+09:00"), calendar: seoul) == "내일 · 11월 20일 (금)")
        #expect(Copy.duePreset(.inAWeek, due: at("2026-11-26T18:00:00+09:00"), calendar: seoul) == "1주 뒤 · 11월 26일 (목)")
    }

    @Test func outcomesNameTheTaskAndTheNewDue() {
        let moved = late.withDue(at("2026-11-20T18:00:00+09:00"))
        #expect(Copy.editOutcome(.moved(before: late, after: moved), calendar: seoul) == "FE-1203 마감을 옮겼어요 · 11월 20일 (금) 18:00")
        #expect(Copy.editOutcome(.moved(before: late, after: late.withDue(nil)), calendar: seoul) == "FE-1203 마감을 없앴어요")
        #expect(Copy.editOutcome(.restored(late), calendar: seoul) == "FE-1203 마감을 되돌렸어요")
        #expect(Copy.editOutcome(.completed(late), calendar: seoul) == "FE-1203 업무를 완료했어요")
    }

    @Test func failuresSayWhatFailedAndWhy() {
        #expect(Copy.editFailure(late, .init(action: .changeDue, error: .conflict)) == "FE-1203 마감을 바꾸지 못했어요 · 다른 사람이 먼저 마감을 바꿨어요")
        #expect(Copy.editFailure(late, .init(action: .changeDue, error: .http(status: 403))) == "FE-1203 마감을 바꾸지 못했어요 · 이 업무를 고칠 권한이 없어요")
        #expect(Copy.editFailure(late, .init(action: .undoDue, error: .network(.notConnectedToInternet))) == "FE-1203 마감을 되돌리지 못했어요 · 네트워크 연결 없음")
        #expect(Copy.editFailure(late, .init(action: .complete, error: .http(status: 404))) == "FE-1203 완료로 바꾸지 못했어요 · 업무를 찾을 수 없어요")
        #expect(Copy.editFailure(late, .init(action: .complete, error: .notApplied, commented: true)) == "FE-1203 댓글은 남겼지만 완료로 바꾸지 못했어요 · Dooray에 반영되지 않았어요")
    }
}

@Suite struct TaskEditStateTests {
    private let snapshot = Snapshot(
        tasks: [task("1", due: "2026-11-10T18:00:00+09:00"), task("2")],
        projects: [],
        fetchedAt: noon
    )

    @Test func aChangedTaskReplacesItsRow() {
        let moved = task("1", due: "2026-11-20T18:00:00+09:00")
        let state = AppState.loaded(snapshot).reduced(by: .taskChanged(moved))
        #expect(state.snapshot?.tasks == [moved, task("2")])
        #expect(state.snapshot?.fetchedAt == noon)
    }

    @Test func aClosedTaskLeavesTheList() {
        let state = AppState.loaded(snapshot).reduced(by: .taskClosed(id: "1"))
        #expect(state.snapshot?.tasks == [task("2")])
    }

    @Test func aStaleListKeepsItsError() {
        let state = AppState.stale(snapshot, .network(.timedOut)).reduced(by: .taskClosed(id: "2"))
        #expect(state == .stale(Snapshot(tasks: [task("1", due: "2026-11-10T18:00:00+09:00")], projects: [], fetchedAt: noon), .network(.timedOut)))
    }

    @Test func withoutAListNothingChanges() {
        #expect(AppState.loading.reduced(by: .taskClosed(id: "1")) == .loading)
        #expect(AppState.authFailed.reduced(by: .taskChanged(task("1"))) == .authFailed)
    }

    @Test func onlySendingLocksTheMenu() {
        #expect(TaskEdit.sending(task("1"), .changeDue).isSending)
        #expect(!TaskEdit.confirmingDone(task("1")).isSending)
        #expect(!TaskEdit.finished(.completed(task("1"))).isSending)
    }
}

private extension DoorayTask {
    func withDue(_ due: Date?) -> DoorayTask {
        with(dueDate: due, updatedAt: updatedAt)
    }
}
