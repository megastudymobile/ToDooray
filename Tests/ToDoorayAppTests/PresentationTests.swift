import DooraySync
import Foundation
import Testing
@testable import ToDoorayApp

private func loaded(_ tasks: [DoorayTask], fetchedAt: Date = noon) -> AppState {
    .loaded(Snapshot(tasks: tasks, projects: [], fetchedAt: fetchedAt))
}

private func title(
    _ state: AppState, at now: Date = noon, filter: TaskFilter = .showAll, display: TaskDisplay = TaskDisplay()
) -> StatusTitle {
    StatusTitle.make(state: state, filter: filter, display: display, now: now, calendar: seoul)
}

@Suite struct StatusTitleTests {
    @Test func showsTheEarliestDeadlineLeftToday() throws {
        let state = loaded(try basicTasks())
        #expect(title(state) == StatusTitle(symbol: .normal, full: "디자인 리뷰 반영", compact: "9"))
    }

    @Test func followsTheClockWithoutARefetch() throws {
        let state = loaded(try basicTasks())
        #expect(title(state, at: at("2026-11-19T18:01:00+09:00")).full == "푸시 알림 문구 수정")
        #expect(title(state, at: at("2026-11-20T00:30:00+09:00")).full == "API 문서 정리")
    }

    @Test func countsOverdueTasksWhenNothingElseIsDueToday() {
        let state = loaded([
            task("1", due: "2026-11-18T18:00:00+09:00"),
            task("2", due: "2026-11-19T09:00:00+09:00"),
            task("3"),
            task("4", due: "2026-11-21T10:00:00+09:00"),
        ])
        #expect(title(state) == StatusTitle(symbol: .normal, full: "마감 지남 2건", compact: "4"))
    }

    @Test func countsOpenTasksWhenNothingIsDueTodayOrOverdue() {
        let state = loaded([task("1"), task("2"), task("3", due: "2026-11-21T10:00:00+09:00")])
        #expect(title(state) == StatusTitle(symbol: .normal, full: "할 일 3건", compact: "3"))
    }

    @Test func saysSoWhenNothingIsOpen() {
        #expect(title(loaded([])) == StatusTitle(symbol: .allDone, full: "할 일 없음", compact: ""))
    }

    @Test func aStaleListRendersLikeAFreshOne() throws {
        let snapshot = Snapshot(tasks: try basicTasks(), projects: [], fetchedAt: noon)
        #expect(title(.stale(snapshot, .rateLimited)) == title(.loaded(snapshot)))
    }

    @Test func statesWithoutAListAskForAttentionOrStayQuiet() {
        #expect(title(.needsSetup) == StatusTitle(symbol: .attention, full: "설정 필요", compact: ""))
        #expect(title(.authFailed) == StatusTitle(symbol: .attention, full: "토큰 확인", compact: ""))
        #expect(title(.failed(.rateLimited)) == StatusTitle(symbol: .attention, full: "", compact: ""))
        #expect(title(.loading) == StatusTitle(symbol: .normal, full: "", compact: ""))
    }

    @Test func capsTheSubjectByDisplayWidth() {
        #expect(TitleText.capped("abcdefghijklmnopqrstuvwxyz") == "abcdefghijklmnopqrstuvwxyz")
        #expect(TitleText.capped("abcdefghijklmnopqrstuvwxyz0") == "abcdefghijklmnopqrstuvwxy…")
        #expect(TitleText.capped("가나다라마바사아자차카타파") == "가나다라마바사아자차카타파")
        #expect(TitleText.capped("가나다라마바사아자차카타파하") == "가나다라마바사아자차카타…")
        #expect(TitleText.capped("API 문서 정리 및 배포 일정 확인") == "API 문서 정리 및 배포 일…")
        #expect(TitleText.capped("릴리스\n노트   검토 ") == "릴리스 노트 검토")
    }

    @Test func neverSplitsAGraphemeWhenCapping() {
        let family = "👨‍👩‍👧‍👦"
        let capped = TitleText.capped(String(repeating: family, count: 14))
        #expect(capped == String(repeating: family, count: 12) + "…")
    }
}

@Suite struct PanelModelTests {
    private func panel(
        _ state: AppState,
        at now: Date = noon,
        filter: TaskFilter = .showAll,
        display: TaskDisplay = TaskDisplay(),
        unreadBriefings: Int? = nil
    ) -> PanelModel {
        PanelModel.make(state: state, filter: filter, display: display, unreadBriefings: unreadBriefings, now: now, calendar: seoul)
    }

    @Test func headerShowsTheDayAndEveryOpenTask() throws {
        let header = panel(loaded(try basicTasks())).header
        #expect(header == PanelModel.Header(weekday: "목요일", date: "2026년 11월 19일", openCount: 9, unreadBriefings: nil))
    }

    @Test func headerShowsTheUnreadBriefingCountEvenBeforeTheList() throws {
        // 브리핑이 켜져 있으면 0도 보인다. 업무 목록을 받기 전이어도 미확인 브리핑 수는 보인다.
        #expect(panel(loaded(try basicTasks()), unreadBriefings: 0).header.unreadBriefings == 0)
        let loading = panel(.loading, unreadBriefings: 2).header
        #expect(loading.openCount == nil)
        #expect(loading.unreadBriefings == 2)
    }

    @Test func withBriefingOnTheCountsAreTabsAndAMissingListShowsADash() throws {
        // 브리핑이 켜져 있으면 두 숫자가 탭이라 목록을 받기 전에도 남은 업무 자리를 '–'로 둔다.
        let loading = panel(.loading, unreadBriefings: 0).header
        #expect(loading.isTabs)
        #expect(loading.openCountText == "–")
        #expect(panel(loaded(try basicTasks()), unreadBriefings: 0).header.openCountText == "9")
        // 브리핑이 꺼져 있으면 탭이 아니고, 목록이 없으면 숫자를 숨긴다.
        let off = panel(.loading).header
        #expect(!off.isTabs)
        #expect(off.openCountText == nil)
    }

    @Test func todayListHoldsEverythingButUpcomingTasksNotStartedInContractOrder() throws {
        guard case .tasks(let today, _, let next) = panel(loaded(try basicTasks())).body else {
            Issue.record("expected a task list")
            return
        }
        #expect(today.map(\.id) == [
            "5000000000000000001", "5000000000000000004", "5000000000000000007", "5000000000000000005",
            "5000000000000000003", "5000000000000000011", "5000000000000000009", "5000000000000000010",
        ])
        #expect(today.map(\.detail) == [
            "FE-1203 · 마감 지남 · 어제 18:00",
            "APP-88 · 오늘 18:00 · 6시간 남음",
            "APP-97 · 오늘 23:59 · 11시간 남음",
            "APP-91 · 진행 중 · 내일 10:00",
            "FE-1215 · 마감 없음",
            "OPS-17 · 마감 없음",
            "OPS-12 · 마감 없음",
            "OPS-15 · 마감 없음",
        ])
        #expect(today.first?.subject == "결제 모듈 오류 수정")
        #expect(today.map(\.urgency) == [.overdue, .dueToday, .dueToday, .upcoming, .noDue, .noDue, .noDue, .noDue])

        #expect(next?.task.id == "5000000000000000008")
        #expect(next?.subject == "온보딩 화면 개선")
        #expect(next?.when == "11월 25일 (수) 18:00")
        #expect(next?.moreCount == 0)
    }

    @Test func workInProgressStaysInTodayWhateverItsDeadline() {
        let state = loaded([
            task("1", due: "2026-11-20T23:59:00+09:00", state: .working),
            task("2", due: "2026-11-20T09:00:00+09:00"),
            task("3", due: "2026-11-21T09:00:00+09:00"),
            task("4", state: .working),
        ])
        guard case .tasks(let today, _, let next) = panel(state).body else {
            Issue.record("expected a task list")
            return
        }
        #expect(today.map(\.id) == ["1", "4"])
        // 마감이 내일 이후인 진행 중 업무만 '진행 중'을 밝힌다. 마감 없는 진행 중 업무는 그대로다.
        #expect(today.map(\.detail) == ["FE-1 · 진행 중 · 내일 23:59", "FE-4 · 마감 없음"])
        #expect(next?.task.id == "2")
        #expect(next?.moreCount == 1)
    }

    @Test func detailsCountDownAndNameOlderDays() {
        let state = loaded([
            task("1", due: "2026-11-19T12:25:30+09:00"),
            task("2", due: "2026-11-19T12:00:20+09:00"),
            task("3", due: "2026-11-19T09:00:00+09:00"),
            task("4", due: "2026-11-17T18:00:00+09:00"),
            task("5", due: "2025-12-31T18:00:00+09:00"),
        ])
        // 문구 형식만 본다. 1년 전 마감도 `today`에 남도록 접기를 끈다.
        guard case .tasks(let today, _, _) = panel(state, display: TaskDisplay(staleAfterDays: nil)).body else {
            Issue.record("expected a task list")
            return
        }
        #expect(Set(today.map(\.detail)) == [
            "FE-1 · 오늘 12:25 · 25분 남음",
            "FE-2 · 오늘 12:00 · 1분 남음",
            "FE-3 · 마감 지남 · 오늘 09:00",
            "FE-4 · 마감 지남 · 11월 17일 18:00",
            "FE-5 · 마감 지남 · 2025년 12월 31일 18:00",
        ])
    }

    @Test func nextLineNamesTheDayBeyondTomorrow() {
        let state = loaded([
            task("1", due: "2026-11-25T18:00:00+09:00"),
            task("2", due: "2027-01-04T09:30:00+09:00"),
            task("3", due: "2027-01-05T09:30:00+09:00"),
        ])
        guard case .tasks(let today, _, let next) = panel(state).body else {
            Issue.record("expected a task list")
            return
        }
        #expect(today.isEmpty)
        #expect(next?.when == "11월 25일 (수) 18:00")
        #expect(next?.moreCount == 2)

        let later = loaded([task("2", due: "2027-01-04T09:30:00+09:00")])
        guard case .tasks(_, _, let nextYear) = panel(later).body else {
            Issue.record("expected a task list")
            return
        }
        #expect(nextYear?.when == "2027년 1월 4일 (월) 09:30")
        #expect(nextYear?.moreCount == 0)
    }

    @Test func footerTellsHowOldTheListIs() {
        let tasks = [task("1")]
        #expect(panel(loaded(tasks, fetchedAt: noon.addingTimeInterval(-20))).footer == "방금 업데이트")
        #expect(panel(loaded(tasks, fetchedAt: noon.addingTimeInterval(-3 * 60))).footer == "3분 전 업데이트")
        #expect(panel(loaded(tasks, fetchedAt: noon.addingTimeInterval(-2 * 3600))).footer == "2시간 전 업데이트")

        let snapshot = Snapshot(tasks: tasks, projects: [], fetchedAt: at("2026-11-19T11:57:00+09:00"))
        #expect(panel(.stale(snapshot, .network(.notConnectedToInternet))).footer == "업데이트 실패 · 네트워크 연결 없음 · 11:57 기준")
        #expect(panel(.stale(snapshot, .http(status: 502))).footer == "업데이트 실패 · Dooray 서버 오류 (502) · 11:57 기준")
    }

    @Test func aStaleListKeepsItsRows() throws {
        let snapshot = Snapshot(tasks: try basicTasks(), projects: [], fetchedAt: noon)
        #expect(panel(.stale(snapshot, .rateLimited)).body == panel(.loaded(snapshot)).body)
    }

    @Test func statesWithoutAListHaveNoCountAndNoFooter() {
        let cases: [(AppState, PanelModel.Body)] = [
            (.needsSetup, .needsSetup),
            (.loading, .loading),
            (.authFailed, .authFailed),
            (.failed(.http(status: 502)), .failed(message: "Dooray 서버 오류 (502)")),
            (.failed(.api(code: -1, message: "일시적인 오류")), .failed(message: "Dooray 오류: 일시적인 오류")),
        ]
        for (state, body) in cases {
            let model = panel(state)
            #expect(model.body == body)
            #expect(model.header.openCount == nil)
            #expect(model.footer == nil)
        }
    }

    @Test func aFilterCountsOnlyVisibleTasksAndSaysHowManyItHides() throws {
        let state = loaded(try basicTasks())
        let filter = TaskFilter(projects: [
            "3000000000000000002": .init(
                code: "APP",
                milestones: .init(picked: ["7000000000000000002": "v1.0.1"], withoutMilestone: true)
            ),
        ])
        let model = panel(state, filter: filter)
        #expect(model.header.openCount == 2)
        guard case .tasks(let today, _, let next) = model.body else {
            Issue.record("expected a task list")
            return
        }
        #expect(today.map(\.id) == ["5000000000000000007"])
        #expect(next?.task.id == "5000000000000000008")
        #expect(model.footer == "방금 업데이트")
        #expect(model.filterNote == "필터 적용 중 · 숨긴 업무 7건")
        #expect(title(state, filter: filter) == StatusTitle(symbol: .normal, full: "푸시 알림 문구 수정", compact: "2"))
    }

    @Test func aFilterThatHidesEverythingIsAllDoneButStillCountsTheHidden() throws {
        let state = loaded(try basicTasks())
        let filter = TaskFilter(projects: [:])
        let model = panel(state, filter: filter)
        #expect(model.body == .allDone)
        #expect(model.header.openCount == 0)
        #expect(model.filterNote == "필터 적용 중 · 숨긴 업무 9건")
        #expect(title(state, filter: filter) == StatusTitle(symbol: .allDone, full: "할 일 없음", compact: ""))
    }

    @Test func directOnlyCountsTheGroupTaskAsHidden() throws {
        let state = loaded(try basicTasks())
        let model = panel(state, filter: TaskFilter(directOnly: true))
        #expect(model.header.openCount == 8)
        #expect(model.filterNote == "필터 적용 중 · 숨긴 업무 1건")
        #expect(title(state, filter: TaskFilter(directOnly: true)).compact == "8")
    }

    @Test func theFilterNoteShowsOnlyWhileAFilterIsOn() throws {
        let tasks = try basicTasks()
        #expect(panel(loaded(tasks)).filterNote == nil)
        let everything = TaskFilter.showAll.pickingEvery(TaskFilter.showAll.choices(tasks: tasks, projects: [], loadedMilestones: [:]))
        #expect(panel(loaded(tasks), filter: everything).filterNote == "필터 적용 중 · 숨긴 업무 0건")
        #expect(panel(.loading, filter: everything).filterNote == nil)
    }

    // MARK: 오래 밀린 업무와 직접 숨긴 업무

    /// 11/1 마감(18일 지남), 11/18 마감(어제), 마감 없음.
    private var lateTasks: [DoorayTask] {
        [
            task("1", due: "2026-11-01T18:00:00+09:00"),
            task("2", due: "2026-11-18T18:00:00+09:00"),
            task("3"),
        ]
    }

    @Test func overdueTasksOlderThanTheThresholdFoldIntoTheirOwnGroup() {
        let model = panel(loaded(lateTasks))
        guard case .tasks(let today, let stale, _) = model.body else {
            Issue.record("expected a task list")
            return
        }
        #expect(today.map(\.id) == ["2", "3"])
        #expect(stale?.rows.map(\.id) == ["1"])
        #expect(stale?.title == "오래 밀린 업무 1건 · 14일 넘게 마감 지남")
        #expect(stale?.rows.first?.detail == "FE-1 · 마감 지남 · 11월 1일 18:00")
        // 접은 업무도 남은 업무다.
        #expect(model.header.openCount == 3)
    }

    @Test func foldingOffKeepsEveryOverdueTaskInToday() {
        let model = panel(loaded(lateTasks), display: TaskDisplay(staleAfterDays: nil))
        guard case .tasks(let today, let stale, _) = model.body else {
            Issue.record("expected a task list")
            return
        }
        #expect(today.map(\.id) == ["1", "2", "3"])
        #expect(stale == nil)
        #expect(title(loaded(lateTasks), display: TaskDisplay(staleAfterDays: nil)).full == "마감 지남 2건")
    }

    @Test func theMenuBarCountsOnlyRecentlyOverdueTasks() {
        #expect(title(loaded(lateTasks)) == StatusTitle(symbol: .normal, full: "마감 지남 1건", compact: "3"))
        // 마감 지남이 모두 오래 밀린 업무면 남은 업무 수를 쓴다.
        #expect(title(loaded([task("1", due: "2026-11-01T18:00:00+09:00")])) == StatusTitle(symbol: .normal, full: "할 일 1건", compact: "1"))
    }

    @Test func aHiddenTaskLeavesTheListTheCountsAndTheMenuBar() {
        var display = TaskDisplay()
        display.hide(lateTasks[1], .untilDueChanges, now: noon, calendar: seoul)
        let model = panel(loaded(lateTasks), display: display)
        guard case .tasks(let today, let stale, _) = model.body else {
            Issue.record("expected a task list")
            return
        }
        #expect(today.map(\.id) == ["3"])
        #expect(stale?.rows.map(\.id) == ["1"])
        #expect(model.header.openCount == 2)
        #expect(model.userHiddenNote == "직접 숨긴 업무 1건")
        #expect(model.filterNote == nil)
        #expect(title(loaded(lateTasks), display: display) == StatusTitle(symbol: .normal, full: "할 일 2건", compact: "2"))
    }

    @Test func theHiddenNoteCountsOnlyTasksTheFilterLetsThrough() {
        var display = TaskDisplay()
        display.hide(lateTasks[1], .untilDueChanges, now: noon, calendar: seoul)
        let filter = TaskFilter(projects: [:])
        let model = panel(loaded(lateTasks), filter: filter, display: display)
        #expect(model.body == .allDone)
        #expect(model.userHiddenNote == nil)
        #expect(model.filterNote == "필터 적용 중 · 숨긴 업무 3건")
    }

    @Test func hidingEveryTaskIsAllDoneWithTheNote() {
        var display = TaskDisplay()
        display.hide(task("3"), .untilDueChanges, now: noon, calendar: seoul)
        let model = panel(loaded([task("3")]), display: display)
        #expect(model.body == .allDone)
        #expect(model.header.openCount == 0)
        #expect(model.userHiddenNote == "직접 숨긴 업무 1건")
    }

    @Test func anEmptyListIsAllDone() {
        let model = panel(loaded([]))
        #expect(model.body == .allDone)
        #expect(model.header.openCount == 0)
    }
}
