// Author: JunyoungJung · 2026-12-02
import Foundation

// 사용자가 메모리 창과 확인 요청 버블에서 직접 고치는 동작. `memory.py`의 `me`, `set`, `remove`,
// `rule`, `ask close`, `ask reopen`, `clear`와 같다. 동작마다 실패하면 메모리를 하나도 바꾸지 않는다.

/// "지우기"의 범위.
public enum MemoryClearScope: String, Sendable {
    /// 브리핑이 기록한 항목과 확인 요청만.
    case briefing
    /// 전부.
    case all
}

extension Memory {
    /// 내 정보를 고친다. 빈 글자를 준 칸은 지우고, 주지 않은 칸은 그대로 둔다.
    public mutating func setMe(_ given: [MeField: String]) throws(MemoryError) {
        var copy = self
        for (field, value) in given {
            let text = try MemoryText.clean(value, limit: MemoryLimit.text, what: field.label)
            copy.me[field] = text.isEmpty ? nil : text
        }
        self = copy
    }

    /// 사람·프로젝트·용어를 넣거나 고친다. 준 칸은 덮어쓰고, 빈 글자로 준 칸은 지우고, 주지 않은
    /// 칸은 그대로 둔다. 항목 전체가 직접 입력이 되고, 그 항목의 확인 요청에서 채워진 칸과 방금 답한
    /// 칸을 뺀다. 확인 요청 버블의 "저장"도 이것을 부른다. 다듬은 이름을 돌려준다.
    @discardableResult
    public mutating func setEntry(_ kind: MemoryKind, name: String, _ given: [MemoryField: String], today: LocalDay) throws(MemoryError) -> String {
        let name = try MemoryText.clean(name, limit: MemoryLimit.name, what: "이름")
        guard !name.isEmpty else { throw MemoryError("이름이 비어 있습니다.") }
        var copy = self
        let entries = copy[kind]
        if entries[name] == nil, entries.count >= kind.capacity {
            throw MemoryError("\(kind.label)은(는) \(kind.capacity)개까지입니다. 쓰지 않는 항목을 지워 주세요.")
        }
        let kept = (entries[name]?.fields ?? [:]).filter { given[$0.key] == nil }
        let fields = kept.merging(try Self.cleanFields(kind, given)) { _, new in new }
        copy[kind][name] = MemoryEntry(fields: fields, author: .user, at: today)
        copy.settleAsk(MemoryTopic(kind: kind, name: name), answered: Set(given.keys))
        self = copy
        return name
    }

    /// 사람·프로젝트·용어 하나와 그 확인 요청을 지운다.
    public mutating func removeEntry(_ kind: MemoryKind, name: String) throws(MemoryError) {
        let name = MemoryText.squeeze(name)
        guard self[kind][name] != nil else { throw MemoryError("그런 \(kind.label)이(가) 없습니다: \(name)") }
        self[kind][name] = nil
        asks.removeAll { $0.id == MemoryTopic(kind: kind, name: name) }
    }

    /// 판단 규칙을 덧붙이고 그 번호를 돌려준다.
    @discardableResult
    public mutating func addRule(_ text: String, today: LocalDay) throws(MemoryError) -> Int {
        let text = try MemoryText.clean(text, limit: MemoryLimit.text, what: "판단 규칙")
        guard !text.isEmpty else { throw MemoryError("판단 규칙이 비어 있습니다.") }
        guard rules.count < MemoryLimit.rules else { throw MemoryError("판단 규칙은 \(MemoryLimit.rules)개까지입니다.") }
        rules.append(MemoryRule(text: text, at: today))
        return rules.count
    }

    /// `number`번(1부터) 판단 규칙을 지운다.
    public mutating func removeRule(number: Int) throws(MemoryError) {
        guard rules.indices.contains(number - 1) else { throw MemoryError("그런 번호의 판단 규칙이 없습니다: \(number)") }
        rules.remove(at: number - 1)
    }

    /// 답하지 않고 닫는다("묻지 않기"). 같은 항목을 브리핑이 다시 묻지 않게 기억해 둔다.
    public mutating func closeAsk(_ topic: MemoryTopic) throws(MemoryError) {
        guard let index = asks.firstIndex(where: { $0.id == topic }) else {
            throw MemoryError("그런 확인 요청이 없습니다: \(topic.name)")
        }
        guard muted.count < MemoryLimit.muted else {
            throw MemoryError("묻지 않는 항목은 \(MemoryLimit.muted)개까지입니다. 다시 묻게 해서 줄여 주세요.")
        }
        asks.remove(at: index)
        muted.append(topic)
    }

    /// 묻지 않는 항목에서 빼 다시 물을 수 있게 한다.
    public mutating func reopenAsk(_ topic: MemoryTopic) throws(MemoryError) {
        let topic = MemoryTopic(kind: topic.kind, name: MemoryText.squeeze(topic.name))
        guard let index = muted.firstIndex(of: topic) else { throw MemoryError("묻지 않는 항목에 없습니다: \(topic.name)") }
        muted.remove(at: index)
    }

    /// 지운 항목 수를 돌려준다. 확인 요청은 범위와 관계없이 모두 지운다.
    @discardableResult
    public mutating func clear(_ scope: MemoryClearScope) -> Int {
        var removed = asks.count
        asks = []
        for kind in MemoryKind.allCases {
            let doomed = self[kind].filter { _, entry in
                if scope == .all { return true }
                if case .briefing = entry.author { return true }
                return false
            }
            for name in doomed.keys { self[kind][name] = nil }
            removed += doomed.count
        }
        if scope == .all {
            removed += rules.count + me.count + muted.count
            rules = []
            me = [:]
            muted = []
        }
        return removed
    }
}

// MARK: - 확인 요청 대기열

extension Memory {
    /// 확인 요청을 쌓는다. 한 항목에 물음 하나만 두고, 새로 넣었거나 물을 것이 늘었을 때 true.
    ///
    /// `guess`는 모르는 칸의 추정 값이다. 새 추정이 같은 칸의 예전 추정을 바꾸고, 출처가 다르면 예전
    /// 추정을 모두 버린다. 추정만 바뀐 것은 물을 것이 늘어난 것이 아니므로 true가 아니다.
    mutating func queueAsk(
        _ topic: MemoryTopic, missing: [MemoryField] = [], seen: [MemoryField: String] = [:],
        guess: [MemoryField: String] = [:], guessSource: Source? = nil, now: Date
    ) -> Bool {
        guard !muted.contains(topic) else { return false }
        let entry = self[topic.kind][topic.name]
        let seen = seen.filter { entry?[$0.key] != $0.value }
        let missing = missing.filter { entry?[$0] == nil }
        guard !missing.isEmpty || !seen.isEmpty else { return false }
        if ask(for: topic) == nil {
            guard asks.count < MemoryLimit.asks else { return false }
            asks.append(MemoryAsk(kind: topic.kind, name: topic.name, at: now))
        }
        let index = asks.firstIndex { $0.id == topic }!
        let before = asks[index]
        asks[index].seen.merge(seen) { _, new in new }
        // 브리핑이 값을 본 칸은 "모름"이 아니라 "이 값이 맞는지"를 묻는다.
        let asked = asks[index]
        asks[index].missing = topic.kind.askFields.filter { field in
            (asked.missing.contains(field) || missing.contains(field)) && asked.seen[field] == nil
        }
        if let guessSource, !guess.isEmpty {
            // 확인 요청 하나는 출처 하나만 보인다. 다른 곳에서 본 추정이 오면 예전 추정을 버린다.
            if asks[index].guessSource != guessSource { asks[index].guess = [:] }
            asks[index].guess.merge(guess) { _, new in new }
            asks[index].guessSource = guessSource
        }
        asks[index].keepGuessesForMissing()
        return asks[index].missing != before.missing || asks[index].seen != before.seen
    }

    /// 쌓여 있는 확인 요청의 모르는 칸 하나에 추정을 보탠다. 그 칸에 이미 추정이 있으면 바꾸지 않는다.
    /// Jev의 소속 추정이 쓴다. 보탰으면 true.
    ///
    /// 다른 칸의 추정과 출처가 다르면 보태지 않는다. 확인 요청 하나는 출처 하나만 보인다.
    public mutating func offerGuess(_ topic: MemoryTopic, field: MemoryField, value: String, source: Source) -> Bool {
        guard let index = asks.firstIndex(where: { $0.id == topic }),
              asks[index].missing.contains(field), asks[index].guess[field] == nil,
              asks[index].guessSource == nil || asks[index].guessSource == source,
              let text = try? MemoryText.clean(value, limit: MemoryLimit.text, what: field.label),
              !text.isEmpty, !MemoryText.looksSecret(text)
        else { return false }
        asks[index].guess[field] = text
        asks[index].guessSource = source
        return true
    }

    /// 항목이 바뀐 뒤 그 항목의 확인 요청을 다시 맞춘다. 채워진 칸과 사용자가 방금 답한 칸은 물음에서
    /// 뺀다. 물을 것이 남지 않으면 확인 요청을 지운다.
    mutating func settleAsk(_ topic: MemoryTopic, answered: Set<MemoryField> = []) {
        guard let index = asks.firstIndex(where: { $0.id == topic }) else { return }
        let entry = self[topic.kind][topic.name]
        asks[index].missing.removeAll { entry?[$0] != nil }
        asks[index].seen = asks[index].seen.filter { field, value in !answered.contains(field) && entry?[field] != value }
        asks[index].keepGuessesForMissing()
        if asks[index].missing.isEmpty, asks[index].seen.isEmpty {
            asks.remove(at: index)
        }
    }
}

extension MemoryAsk {
    /// 추정은 아직 모르는 칸에만 남긴다. 추정이 없어지면 출처도 지운다.
    mutating func keepGuessesForMissing() {
        guess = guess.filter { missing.contains($0.key) }
        if guess.isEmpty { guessSource = nil }
    }
}

