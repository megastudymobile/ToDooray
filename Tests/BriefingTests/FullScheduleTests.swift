// Author: JunyoungJung · 2026-12-02
import Foundation
import Testing
@testable import Briefing

// 오늘 전체 브리핑의 일정을 가짜 시계로 확인한다. 2026-12-02는 수요일(09:30–18:30), 12-04는
// 금요일(09:30–18:00), 12-05는 토요일이다. 주기는 기본 2시간이다.

@Suite struct FullScheduleTests {
    private let settings = BriefingSettings()

    /// 앱이 이미 켜져 있던 것처럼, 같은 날 앞선 틱에서 켜져 있는 것을 본 일정.
    private func schedule(seenAt time: String, settings: BriefingSettings? = nil) -> FullSchedule {
        var schedule = FullSchedule()
        schedule.observe(settings: settings ?? self.settings, isOn: true, now: at(time), in: seoul)
        return schedule
    }

    private func due(_ schedule: FullSchedule, _ time: String, settings: BriefingSettings? = nil) -> Date? {
        schedule.dueSlot(now: at(time), settings: settings ?? self.settings, in: seoul)
    }

    @Test func slotsFollowEachWeekdaysHours() {
        func slots(_ date: String, every hours: Int) -> [Date] {
            var settings = BriefingSettings()
            settings.fullIntervalHours = hours
            return FullSchedule.slots(on: day(date), settings: settings, in: seoul)
        }
        func times(_ date: String, _ clock: [String]) -> [Date] {
            clock.map { at("\(date)T\($0):00+09:00") }
        }
        #expect(slots("2026-12-02", every: 2) == times("2026-12-02", ["09:30", "11:30", "13:30", "15:30", "17:30"]))
        // 금요일은 18:00에 끝나므로 3시간 주기의 18:30은 없다.
        #expect(slots("2026-12-04", every: 3) == times("2026-12-04", ["09:30", "12:30", "15:30"]))
        #expect(slots("2026-12-02", every: 3) == times("2026-12-02", ["09:30", "12:30", "15:30", "18:30"]))
        #expect(slots("2026-12-05", every: 2).isEmpty)
    }

    @Test func eachSlotRunsOnceAfterItsTime() {
        var schedule = schedule(seenAt: "2026-12-02T09:29:00+09:00")
        #expect(due(schedule, "2026-12-02T09:29:00+09:00") == nil)
        #expect(due(schedule, "2026-12-02T09:30:00+09:00") == at("2026-12-02T09:30:00+09:00"))

        schedule.succeed(at: at("2026-12-02T09:36:00+09:00"))
        #expect(due(schedule, "2026-12-02T09:40:00+09:00") == nil)
        #expect(due(schedule, "2026-12-02T11:29:00+09:00") == nil)
        #expect(due(schedule, "2026-12-02T11:30:00+09:00") == at("2026-12-02T11:30:00+09:00"))
        #expect(schedule.nextRun(after: at("2026-12-02T09:40:00+09:00"), settings: settings, in: seoul) == at("2026-12-02T11:30:00+09:00"))
    }

    @Test func missedSlotsAfterAWakeCollapseIntoOneCatchUp() {
        var schedule = schedule(seenAt: "2026-12-02T09:36:00+09:00")
        schedule.succeed(at: at("2026-12-02T09:36:00+09:00"))

        // 09:40에 잠들어 14:10에 깨어났다. 11:30과 13:30을 지나쳤지만 13:30 한 번만 보충한다.
        #expect(due(schedule, "2026-12-02T14:10:00+09:00") == at("2026-12-02T13:30:00+09:00"))
        schedule.succeed(at: at("2026-12-02T14:16:00+09:00"))
        #expect(due(schedule, "2026-12-02T14:20:00+09:00") == nil)
        #expect(due(schedule, "2026-12-02T15:29:00+09:00") == nil)
        #expect(due(schedule, "2026-12-02T15:30:00+09:00") == at("2026-12-02T15:30:00+09:00"))
    }

    @Test func launchingTheAppCatchesUpFromTodaysRecord() {
        // 오늘 전체 브리핑을 한 번도 돌지 않았으면 11:40에 켠 앱은 11:30 한 번만 보충한다. 오늘 기록에
        // 11:35에 끝난 전체 브리핑이 있으면 보충하지 않는다.
        var schedule = FullSchedule()
        schedule.observe(settings: settings, isOn: true, now: at("2026-12-02T11:40:00+09:00"), in: seoul)
        #expect(due(schedule, "2026-12-02T11:40:00+09:00") == at("2026-12-02T11:30:00+09:00"))
        schedule.remember(lastRunAt: at("2026-12-02T11:35:00+09:00"))
        #expect(due(schedule, "2026-12-02T11:40:00+09:00") == nil)
    }

    @Test func fridayEndsEarly() {
        var schedule = schedule(seenAt: "2026-12-04T15:40:00+09:00")
        schedule.succeed(at: at("2026-12-04T15:36:00+09:00"))
        #expect(due(schedule, "2026-12-04T17:59:00+09:00") == at("2026-12-04T17:30:00+09:00"))
        // 18:00이 지나면 17:30을 돌지 않았어도 보충하지 않는다.
        #expect(due(schedule, "2026-12-04T18:01:00+09:00") == nil)
        #expect(schedule.nextRun(after: at("2026-12-04T17:40:00+09:00"), settings: settings, in: seoul) == nil)
    }

    @Test func nothingRunsOutsideWorkHoursOrOnARestDay() {
        var everyThree = BriefingSettings()
        everyThree.fullIntervalHours = 3
        let schedule = schedule(seenAt: "2026-12-02T08:00:00+09:00", settings: everyThree)
        #expect(due(schedule, "2026-12-02T08:00:00+09:00", settings: everyThree) == nil)
        // 18:30 슬롯은 종료 시각 자체라 그때만 돈다. 19:00에 깨어나면 보충하지 않는다.
        #expect(due(schedule, "2026-12-02T18:30:00+09:00", settings: everyThree) == at("2026-12-02T18:30:00+09:00"))
        #expect(due(schedule, "2026-12-02T19:00:00+09:00", settings: everyThree) == nil)
        #expect(due(schedule, "2026-12-05T11:00:00+09:00", settings: everyThree) == nil)
    }

    @Test func aPreviousDaysSlotIsNeverCaughtUp() {
        var schedule = schedule(seenAt: "2026-12-01T17:00:00+09:00")
        schedule.succeed(at: at("2026-12-01T15:36:00+09:00"))
        // 화요일 17:30을 놓치고 수요일 아침에 켰다. 업무 시작 전에는 아무것도 돌지 않고, 09:30부터 오늘 것만 돈다.
        schedule.observe(settings: settings, isOn: true, now: at("2026-12-02T09:00:00+09:00"), in: seoul)
        #expect(due(schedule, "2026-12-02T09:00:00+09:00") == nil)
        #expect(due(schedule, "2026-12-02T09:30:00+09:00") == at("2026-12-02T09:30:00+09:00"))
    }

    @Test func changingTheIntervalMidDayWaitsForTheNextSlot() {
        var schedule = schedule(seenAt: "2026-12-02T09:40:00+09:00")
        schedule.succeed(at: at("2026-12-02T09:36:00+09:00"))

        // 11:10에 2시간을 1시간으로 바꿨다. 새 일정의 10:30은 바뀌기 전 시각이라 보충하지 않는다.
        var hourly = settings
        hourly.fullIntervalHours = 1
        schedule.observe(settings: hourly, isOn: true, now: at("2026-12-02T11:10:00+09:00"), in: seoul)
        #expect(due(schedule, "2026-12-02T11:10:00+09:00", settings: hourly) == nil)
        #expect(schedule.nextRun(after: at("2026-12-02T11:10:00+09:00"), settings: hourly, in: seoul) == at("2026-12-02T11:30:00+09:00"))
        #expect(due(schedule, "2026-12-02T11:30:00+09:00", settings: hourly) == at("2026-12-02T11:30:00+09:00"))

        // 다음 날은 바뀐 일정으로 처음부터 돈다.
        schedule.observe(settings: hourly, isOn: true, now: at("2026-12-03T09:30:00+09:00"), in: seoul)
        #expect(due(schedule, "2026-12-03T09:30:00+09:00", settings: hourly) == at("2026-12-03T09:30:00+09:00"))
    }

    @Test func turningBriefingsOnMidDayWaitsForTheNextSlot() {
        var schedule = FullSchedule()
        schedule.observe(settings: settings, isOn: false, now: at("2026-12-02T10:00:00+09:00"), in: seoul)
        schedule.observe(settings: settings, isOn: true, now: at("2026-12-02T10:05:00+09:00"), in: seoul)
        #expect(due(schedule, "2026-12-02T10:05:00+09:00") == nil)
        #expect(due(schedule, "2026-12-02T11:30:00+09:00") == at("2026-12-02T11:30:00+09:00"))
    }

    @Test func aFailedSlotIsTriedOnceMoreThenWaitsForTheNext() {
        var schedule = schedule(seenAt: "2026-12-02T11:00:00+09:00")
        schedule.succeed(at: at("2026-12-02T09:36:00+09:00"))
        let slot = at("2026-12-02T11:30:00+09:00")

        schedule.fail(slot: slot, now: at("2026-12-02T11:31:00+09:00"))
        #expect(due(schedule, "2026-12-02T11:35:00+09:00") == nil)
        #expect(due(schedule, "2026-12-02T11:41:00+09:00") == slot)
        schedule.fail(slot: slot, now: at("2026-12-02T11:42:00+09:00"))
        #expect(due(schedule, "2026-12-02T11:55:00+09:00") == nil)
        #expect(due(schedule, "2026-12-02T13:29:00+09:00") == nil)
        #expect(due(schedule, "2026-12-02T13:30:00+09:00") == at("2026-12-02T13:30:00+09:00"))

        // "지금 브리핑"의 실패는 일정을 바꾸지 않는다.
        schedule.fail(slot: nil, now: at("2026-12-02T13:30:00+09:00"))
        #expect(due(schedule, "2026-12-02T13:31:00+09:00") == at("2026-12-02T13:30:00+09:00"))
    }
}
