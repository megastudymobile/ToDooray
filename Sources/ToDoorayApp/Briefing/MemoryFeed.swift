// Author: JunyoungJung · 2026-12-02
import Briefing
import Foundation
import Observation

/// 메모리 창과 브리핑 창이 함께 보는 메모리. 고칠 때마다 `MemoryStore`에 쓰고 다시 읽는다. 사용자가
/// 고친 항목은 모두 직접 입력이 된다.
@MainActor
@Observable
final class MemoryFeed {
    private(set) var memory = Memory()
    /// 메모리 파일을 읽지 못한 이유. 읽었으면 nil. 이때는 고치지 못한다.
    private(set) var loadError: String?

    @ObservationIgnored let store: MemoryStore
    /// 앱 시계. 디버그 콘솔이 멈춘 시계도 같은 날짜를 적는다.
    @ObservationIgnored private let clock: () -> Date

    init(store: MemoryStore, clock: @escaping () -> Date = { Date() }) {
        self.store = store
        self.clock = clock
    }

    var page: MemoryPage { MemoryPage.make(memory: memory) }

    func reload() async {
        do throws(MemoryError) {
            memory = try await store.load()
            loadError = nil
        } catch {
            memory = Memory()
            loadError = error.message
        }
    }

    /// 확인 요청에 답한다. 답은 직접 입력으로 저장하고, 채워진 칸은 물음에서 빠진다. 빈 칸은 보내지 않는다.
    func answer(_ topic: MemoryTopic, _ values: [MemoryField: String]) async throws(MemoryError) {
        let given = AnswerForm.answers(values, keepingBlanks: false)
        guard !given.isEmpty else { throw MemoryError("답을 하나 이상 적어 주세요.") }
        try await change { memory, today throws(MemoryError) in
            try memory.setEntry(topic.kind, name: topic.name, given, today: today)
        }
    }

    /// "묻지 않기".
    func mute(_ topic: MemoryTopic) async throws(MemoryError) {
        try await change { memory, _ throws(MemoryError) in try memory.closeAsk(topic) }
    }

    /// 묻지 않는 항목을 다시 물을 수 있게 한다.
    func reopen(_ topic: MemoryTopic) async throws(MemoryError) {
        try await change { memory, _ throws(MemoryError) in try memory.reopenAsk(topic) }
    }

    func setMe(_ field: MeField, _ value: String) async throws(MemoryError) {
        guard (memory.me[field] ?? "") != value.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
        try await change { memory, _ throws(MemoryError) in try memory.setMe([field: value]) }
    }

    /// 판단 규칙을 덧붙이고 그 번호를 돌려준다.
    @discardableResult
    func addRule(_ text: String) async throws(MemoryError) -> Int {
        try await change { memory, today throws(MemoryError) in try memory.addRule(text, today: today) }
    }

    func removeRule(number: Int) async throws(MemoryError) {
        try await change { memory, _ throws(MemoryError) in try memory.removeRule(number: number) }
    }

    /// 사람·프로젝트·용어를 넣거나 고친다. 빈 칸은 지운다.
    func saveEntry(_ kind: MemoryKind, name: String, _ values: [MemoryField: String]) async throws(MemoryError) {
        let given = AnswerForm.answers(values, keepingBlanks: true)
        try await change { memory, today throws(MemoryError) in
            try memory.setEntry(kind, name: name, given, today: today)
        }
    }

    func removeEntry(_ kind: MemoryKind, name: String) async throws(MemoryError) {
        try await change { memory, _ throws(MemoryError) in try memory.removeEntry(kind, name: name) }
    }

    /// "브리핑이 기록한 것만 지우기". 지운 수를 돌려준다.
    @discardableResult
    func clearBriefingEntries() async throws(MemoryError) -> Int {
        try await change { memory, _ in memory.clear(.briefing) }
    }

    /// 통째로 바꾼다. 디버그 콘솔이 쓴다.
    func replace(with memory: Memory) async throws(MemoryError) {
        try await store.replace(with: memory)
        await reload()
    }

    /// 브리핑처럼 제안을 보탠다. 디버그 콘솔이 쓴다.
    func learn(_ proposal: MemoryProposal, myName: String?) async throws(MemoryError) -> LearnResult {
        do throws(MemoryError) {
            let result = try await store.learn(proposal, myName: myName, now: clock())
            await reload()
            return result
        } catch {
            await reload()
            throw error
        }
    }

    /// 저장소에서 고치고 다시 읽는다. 실패해도 다시 읽어 화면이 파일과 같게 한다.
    @discardableResult
    private func change<Value: Sendable>(_ edit: @escaping @Sendable (inout Memory, LocalDay) throws(MemoryError) -> Value) async throws(MemoryError) -> Value {
        do throws(MemoryError) {
            let value = try await store.edit(now: clock(), edit)
            await reload()
            return value
        } catch {
            await reload()
            throw error
        }
    }
}
