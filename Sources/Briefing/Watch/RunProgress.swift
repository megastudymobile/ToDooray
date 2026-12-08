// Author: JunyoungJung · 2026-12-08
import Foundation

/// 만드는 중인 브리핑 하나의 단계. 브리핑 탭의 "만드는 중" 메시지와 아래 줄의 "n/전체 단계"가 읽는다.
///
/// 오늘 전체 브리핑: 메신저 → 업무 → 메일(계정이 있을 때) → Slack(읽게 했을 때) → 분석.
/// 실시간 브리핑: 새 요청(이미 끝남) → Slack(읽게 했을 때) → 분석.
///
/// 단계는 앞으로만 간다. 감시기가 수집을 마칠 때마다 넘기고(`complete`), 실행기가 알린 진행으로
/// Slack과 분석을 넘긴다(`apply`). 실행기가 아무것도 알리지 않아도 실행이 끝나면 브리핑이 이 자리를
/// 대신하므로, 표시가 뒤로 가거나 멈춘 단계를 끝났다고 하지는 않는다.
public struct RunProgress: Equatable, Sendable {
    public enum Step: String, Equatable, Sendable {
        case messenger, tasks, mail
        /// 실시간 감시가 찾은 새 요청. 실행 전에 이미 끝나 있다.
        case requests
        case slack, analysis
    }

    public struct Item: Equatable, Sendable {
        public let step: Step
        /// 읽은 수. 메신저·업무·메일·새 요청은 건수, Slack은 도구 호출 횟수다. 셀 것이 없으면 nil.
        public var count: Int?
    }

    public enum ItemState: Equatable, Sendable {
        case done, now, waiting
    }

    /// 실행 하나를 가리킨다. 앞 실행이 늦게 보낸 진행을 걸러 낸다.
    public let id: UUID
    public let kind: Briefing.Kind
    public let runner: RunnerName
    /// 새 요청을 Jev가 판정했다. 실시간 브리핑의 첫 단계 이름이 바뀐다.
    public let judgedByJev: Bool
    public let startedAt: Date
    public private(set) var items: [Item]
    /// 지금 하는 단계의 위치(0부터).
    public private(set) var current: Int

    /// 오늘 전체 브리핑. 첫 단계(메신저)를 하는 중이다.
    public static func full(runner: RunnerName, readsMail: Bool, readsSlack: Bool, startedAt: Date, id: UUID = UUID()) -> RunProgress {
        var steps: [Step] = [.messenger, .tasks]
        if readsMail { steps.append(.mail) }
        if readsSlack { steps.append(.slack) }
        steps.append(.analysis)
        return RunProgress(id: id, kind: .full, runner: runner, judgedByJev: false, startedAt: startedAt, steps: steps, current: 0)
    }

    /// 실시간 브리핑. 새 요청 단계는 끝났고 다음 단계를 하는 중이다.
    public static func realtime(
        requests: Int, runner: RunnerName, judgedByJev: Bool, readsSlack: Bool, startedAt: Date, id: UUID = UUID()
    ) -> RunProgress {
        var progress = RunProgress(
            id: id, kind: .realtime, runner: runner, judgedByJev: judgedByJev, startedAt: startedAt,
            steps: readsSlack ? [.requests, .slack, .analysis] : [.requests, .analysis], current: 0
        )
        progress.complete(.requests, count: requests)
        return progress
    }

    private init(id: UUID, kind: Briefing.Kind, runner: RunnerName, judgedByJev: Bool, startedAt: Date, steps: [Step], current: Int) {
        self.id = id
        self.kind = kind
        self.runner = runner
        self.judgedByJev = judgedByJev
        self.startedAt = startedAt
        self.items = steps.map { Item(step: $0, count: nil) }
        self.current = current
    }

    /// 지금 단계의 번호(1부터). "4/5 단계"의 4.
    public var number: Int { current + 1 }
    public var total: Int { items.count }
    /// 실시간 브리핑이 확인하는 새 요청 수. 전체 브리핑은 0이다.
    public var requestCount: Int { items.first { $0.step == .requests }?.count ?? 0 }

    public func state(at index: Int) -> ItemState {
        index < current ? .done : (index == current ? .now : .waiting)
    }

    /// 수집 단계 하나를 마쳤다. 읽은 수를 적고 다음 단계로 넘어간다. 이미 지난 단계면 수만 적는다.
    /// 읽지 못하고 넘어가면 `count`가 nil이다.
    public mutating func complete(_ step: Step, count: Int?) {
        guard let index = items.firstIndex(where: { $0.step == step }) else { return }
        items[index].count = count
        current = max(current, min(index + 1, items.count - 1))
    }

    /// 실행기가 알린 진행을 반영한다. 바뀌었으면 true.
    @discardableResult
    public mutating func apply(_ activity: RunnerActivity) -> Bool {
        switch activity {
        case .readSlack:
            guard let index = items.firstIndex(where: { $0.step == .slack }), current <= index else { return false }
            current = index
            items[index].count = (items[index].count ?? 0) + 1
            return true
        case .analyzing:
            guard let index = items.firstIndex(where: { $0.step == .analysis }), current < index else { return false }
            current = index
            return true
        }
    }
}
