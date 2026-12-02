// Author: JunyoungJung · 2026-12-02
import Foundation

/// 오늘 전체 브리핑을 언제 실행할지. 입출력 없이 설정과 시각, 실행 결과만 받는다. 감시기(`Watcher`)가
/// 틱마다 묻고, 실시간 브리핑과 같은 실행 자리를 차례로 쓴다.
///
/// 실행 시각(슬롯)은 요일마다 `WorkHours.fullRunTimes(on:every:)`다. 지금 이전의 가장 늦은 슬롯을
/// 오늘 아직 돌지 않았으면 실행할 때다. 그래서 잠자기나 앱 종료로 지나친 슬롯이 여럿이어도 깨어난 뒤
/// 한 번만 보충한다. 지난 날의 슬롯은 보충하지 않고, 업무 시간 밖에서는 실행하지 않는다.
///
///     09:30 ── 11:30 ── 13:30 ── 15:30 ── 17:30      (금요일 09:30–18:00, 2시간마다)
///              ▲ 11:40에 깨어남: 11:30을 한 번 보충
///                        ▲ 14:10에 깨어남(11:30 뒤 잠): 13:30만 보충
///
/// 하루 중에 업무 시간이나 주기가 바뀌면 바뀐 시각 전의 슬롯은 보충하지 않고 다음 슬롯을 기다린다.
/// 브리핑을 막 켰을 때도 같다. 앱을 켰을 때는 오늘 기록의 마지막 전체 브리핑과 비교해 보충한다.
public struct FullSchedule: Equatable, Sendable {
    /// 실패한 실행을 다시 해 보는 간격. 전체 브리핑은 하루치를 다시 읽으므로 실시간보다 길게 둔다.
    public static let retryDelay: TimeInterval = 10 * 60
    /// 한 슬롯에서 시도하는 최대 횟수. 모두 실패하면 다음 슬롯을 기다린다.
    public static let attemptsPerSlot = 2

    /// 오늘 마지막으로 성공한 전체 브리핑이 끝난 시각. "지금 브리핑"도 센다.
    public private(set) var lastRunAt: Date?
    /// 마지막으로 본 날의 슬롯과 켜짐. 하루 중의 일정 변경과 켜기를 알아본다.
    private var observed: Observation?
    /// 오늘 일정이 바뀌었거나 브리핑을 켠 시각. 이 시각 전의 슬롯은 보충하지 않는다.
    private var changedAt: Date?
    private var failure: Failure?

    private struct Observation: Equatable, Sendable {
        var day: LocalDay
        var slots: [Date]
        var isOn: Bool
    }

    private struct Failure: Equatable, Sendable {
        var slot: Date
        var attempts: Int
        var retryAt: Date
    }

    public init() {}

    /// `day`의 슬롯. 쉬는 날이면 비어 있다.
    public static func slots(on day: LocalDay, settings: BriefingSettings, in timeZone: TimeZone) -> [Date] {
        settings.workHours
            .fullRunTimes(on: day.weekday, every: settings.fullIntervalHours)
            .map { day.date(at: $0, in: timeZone) }
    }

    /// 틱마다 지금의 설정과 켜짐을 알린다. 같은 날 슬롯이 바뀌었거나 꺼져 있다가 켜졌으면 지금을
    /// 바뀐 시각으로 기억한다. 날이 바뀌면 전날의 실패와 변경을 잊는다.
    public mutating func observe(settings: BriefingSettings, isOn: Bool, now: Date, in timeZone: TimeZone) {
        let today = LocalDay(containing: now, in: timeZone)
        let slots = Self.slots(on: today, settings: settings, in: timeZone)
        if let observed, observed.day == today {
            let turnedOn = isOn && !observed.isOn
            if turnedOn || observed.slots != slots { changedAt = now }
        } else {
            changedAt = nil
            failure = nil
        }
        observed = Observation(day: today, slots: slots, isOn: isOn)
    }

    /// 앱을 다시 켰을 때 오늘 기록에서 찾은 마지막 전체 브리핑의 시각.
    public mutating func remember(lastRunAt date: Date) {
        lastRunAt = max(lastRunAt ?? date, date)
    }

    /// 지금 실행해야 하는 슬롯. 없으면 nil.
    public func dueSlot(now: Date, settings: BriefingSettings, in timeZone: TimeZone) -> Date? {
        guard settings.workHours.isWorkTime(now, in: timeZone) else { return nil }
        let today = LocalDay(containing: now, in: timeZone)
        guard let slot = Self.slots(on: today, settings: settings, in: timeZone).last(where: { $0 <= now }) else { return nil }
        if let lastRunAt, lastRunAt >= slot { return nil }
        if let changedAt, LocalDay(containing: changedAt, in: timeZone) == today, slot < changedAt { return nil }
        if let failure, failure.slot == slot, failure.attempts >= Self.attemptsPerSlot || now < failure.retryAt { return nil }
        return slot
    }

    /// 오늘 남은 다음 슬롯. 남은 것이 없으면 nil.
    public func nextRun(after now: Date, settings: BriefingSettings, in timeZone: TimeZone) -> Date? {
        let today = LocalDay(containing: now, in: timeZone)
        return Self.slots(on: today, settings: settings, in: timeZone).first { $0 > now }
    }

    /// 전체 브리핑이 `date`에 끝났다. 그 전의 슬롯은 모두 돈 것이다.
    public mutating func succeed(at date: Date) {
        remember(lastRunAt: date)
        failure = nil
    }

    /// 슬롯의 실행이 실패했다. `retryDelay` 뒤에 한 번 더 해 본다. "지금 브리핑"(`slot`이 nil)의
    /// 실패는 일정을 바꾸지 않는다.
    public mutating func fail(slot: Date?, now: Date) {
        guard let slot else { return }
        var attempts = 1
        if let failure, failure.slot == slot { attempts = failure.attempts + 1 }
        failure = Failure(slot: slot, attempts: attempts, retryAt: now + Self.retryDelay)
    }
}
