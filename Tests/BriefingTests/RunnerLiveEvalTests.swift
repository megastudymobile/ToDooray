// Author: JunyoungJung · 2026-12-02
import Foundation
import Testing
@testable import Briefing

/// 실제 계정으로 `fixtures/briefing/eval/<사례>.json`을 돌리는 판단 평가. 모델을 실제로 부르므로
/// 시간과 비용이 들고, `TODOORAY_LIVE_EVAL`이 있을 때만 돈다.
///
///     TODOORAY_LIVE_EVAL=claude:opus:medium:3 swift test --filter RunnerLiveEvalTests
///     TODOORAY_LIVE_EVAL=codex:::1 swift test --filter RunnerLiveEvalTests
///     TODOORAY_LIVE_EVAL=claude:opus:medium:2 TODOORAY_LIVE_EVAL_CASE=full swift test --filter RunnerLiveEvalTests
///
/// 값은 `실행기:모델:추론 강도:횟수`이고, 빈 모델·강도는 실행기 기본값이다. 사례는
/// `TODOORAY_LIVE_EVAL_CASE`(기본 `basic`, 실시간)이고 `full`은 오늘 전체 브리핑이다. 통과 조건은 실행마다
/// `expect.todo` 항목의 키가 하나 이상 `refs`에 있고 `expect.not_todo`의 키가 하나도 없는 것이다. 사례에
/// `expect.handled`가 있으면 그 항목의 키가 하나 이상 처리한 일의 `refs`에 있어야 하고, `expect.min_digests`가
/// 있으면 대화 요약이 그 수 이상이어야 한다. `TODOORAY_LIVE_EVAL_SLACK=1`이면 Slack 확인을 요구하는
/// 입력으로 돌린다.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["TODOORAY_LIVE_EVAL"] != nil))
struct RunnerLiveEvalTests {
    struct Expect: Decodable {
        struct Item: Decodable {
            let what: String
            let keys: [String]
        }

        let todo: [Item]
        let notTodo: [Item]
        let handled: [Item]?
        let minDigests: Int?

        enum CodingKeys: String, CodingKey {
            case todo, notTodo = "not_todo", handled, minDigests = "min_digests"
        }
    }

    struct Case: Decodable {
        let expect: Expect
    }

    struct Plan: Sendable {
        let kind: RunnerKind
        let choice: ModelChoice
        let runs: Int

        init() throws {
            let value = ProcessInfo.processInfo.environment["TODOORAY_LIVE_EVAL"] ?? ""
            let parts = value.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 4, let name = RunnerName(rawValue: parts[0]), let effort = Effort(rawValue: parts[2]), let runs = Int(parts[3]) else {
                throw PlanError.unreadable(value)
            }
            kind = .named(name)
            choice = ModelChoice(model: parts[1], effort: effort)
            self.runs = runs
        }
    }

    enum PlanError: Error {
        case unreadable(String)
    }

    @Test func evalCase() async throws {
        let plan = try Plan()
        let name = ProcessInfo.processInfo.environment["TODOORAY_LIVE_EVAL_CASE"] ?? "basic"
        let url = fixturesRoot.appending(path: "eval/\(name).json")
        let expect = try JSONDecoder().decode(Case.self, from: Data(contentsOf: url)).expect
        let fixture = try BriefingInput.decode(from: Data(contentsOf: url))
        let input = ProcessInfo.processInfo.environment["TODOORAY_LIVE_EVAL_SLACK"] == "1"
            ? fixture.with(slack: SlackCheckpoint(checkedAt: fixture.now, reported: []))
            : fixture
        let scratch = ProcessInfo.processInfo.environment["TODOORAY_TEST_SCRATCH"].map { URL(filePath: $0) }
            ?? FileManager.default.temporaryDirectory
        let base = scratch.appending(path: "live-eval")
        let environment = ProcessInfo.processInfo.environment

        let results = await withTaskGroup(of: (Int, Result<RunReport, RunFailure>, Double).self) { group in
            for number in 1...plan.runs {
                group.addTask {
                    let runner = Runner(directory: base.appending(path: "run-\(number)"), environment: environment)
                    let started = ContinuousClock.now
                    let result = await runner.run(kind: plan.kind, input: input, settings: plan.choice)
                    let elapsed = ContinuousClock.now - started
                    return (number, result, Double(elapsed.components.seconds))
                }
            }
            var collected: [(Int, Result<RunReport, RunFailure>, Double)] = []
            for await result in group { collected.append(result) }
            return collected.sorted { $0.0 < $1.0 }
        }

        for (number, result, seconds) in results {
            switch result {
            case .failure(let failure):
                print("[live-eval] \(number)회차 실패: \(failure) · \(seconds)초")
                Issue.record("\(number)회차 실패: \(failure)")
            case .success(let report):
                let briefing = report.briefing
                let refs = Set(briefing.todos.flatMap(\.refs).map(\.description))
                let handledRefs = Set(briefing.handled.flatMap(\.refs).map(\.description))
                let missed = expect.todo.filter { refs.isDisjoint(with: $0.keys) }.map(\.what)
                let wrong = expect.notTodo.filter { !refs.isDisjoint(with: $0.keys) }.map(\.what)
                let unhandled = (expect.handled ?? []).filter { handledRefs.isDisjoint(with: $0.keys) }.map(\.what)
                let fewDigests = briefing.digests.count < (expect.minDigests ?? 0)
                let cost = report.costUSD.map { String(format: " · $%.2f", $0) } ?? ""
                let verdict = missed.isEmpty && wrong.isEmpty && unhandled.isEmpty && !fewDigests ? "통과" : "실패"
                print("[live-eval] \(number)회차 \(verdict) · \(seconds)초\(cost) · 할 일 \(briefing.todos.count)건 · 처리 \(briefing.handled.count)건 · 요약 \(briefing.digests.count)건 · refs \(refs.sorted()) · 버린 참조 \(report.droppedRefs) · 기본값 재실행 \(report.usedRunnerDefault) · 확인 범위 \(briefing.coverage)")
                for todo in briefing.todos {
                    print("[live-eval]   - \(todo.title) | \(todo.nextAction) | 기한 \(todo.due ?? "-") (\(todo.dueAt.map { "\($0)" } ?? "-")) | \(todo.place)")
                }
                for item in briefing.handled {
                    print("[live-eval]   처리: \(item.summary) | \(item.evidence) | \(item.refs.map(\.description))")
                }
                for digest in briefing.digests {
                    print("[live-eval]   요약: \(digest.source.rawValue) \(digest.place) | \(digest.text)")
                }
                #expect(missed.isEmpty, "\(number)회차 빠진 할 일: \(missed)")
                #expect(wrong.isEmpty, "\(number)회차 잘못 올린 것: \(wrong)")
                #expect(unhandled.isEmpty, "\(number)회차 처리한 일에 없는 것: \(unhandled)")
                #expect(!fewDigests, "\(number)회차 대화 요약 \(briefing.digests.count)건")
            }
        }
    }
}
