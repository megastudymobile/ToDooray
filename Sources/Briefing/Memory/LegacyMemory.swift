// Author: JunyoungJung · 2026-12-02
import Foundation

/// 기존 브리핑(dooray-slack-briefing 저장소)의 메모리 파일 `briefing-memory.json`. 처음 한 번 읽어
/// 앱 메모리로 옮긴다(정한 것 2). 읽기만 하고 절대 쓰지 않는다.
public enum LegacyMemory {
    /// `memory.py`의 `memory_path()`와 같다: `DOORAY_BRIEFING_MEMORY`가 있으면 그 파일, 없으면 체크포인트
    /// (`DOORAY_BRIEFING_STATE`, 없으면 `$XDG_STATE_HOME/dooray/team-briefing-v1.json`, 그것도 없으면
    /// `~/.local/state/dooray/team-briefing-v1.json`)와 같은 폴더의 `briefing-memory.json`.
    public static func file(environment: [String: String], home: String) -> URL {
        func value(_ key: String) -> String? {
            environment[key].flatMap { $0.isEmpty ? nil : $0 }
        }
        if let chosen = value("DOORAY_BRIEFING_MEMORY") {
            return URL(filePath: expandingTilde(chosen, home: home))
        }
        let stateHome = value("XDG_STATE_HOME") ?? "\(home)/.local/state"
        let checkpoint = value("DOORAY_BRIEFING_STATE") ?? "\(stateHome)/dooray/team-briefing-v1.json"
        return URL(filePath: expandingTilde(checkpoint, home: home))
            .deletingLastPathComponent()
            .appending(path: "briefing-memory.json")
    }

    /// 기존 파일을 앱 메모리로 바꾼다. `memory.py`의 `validate`와 같은 규칙으로 확인한다. 날짜만 있는
    /// 기존 확인 요청은 그날 0시에 물은 것으로, 날짜가 없거나 틀린 항목은 `now`에 적은 것으로 친다.
    static func parse(_ data: Data, now: Date, timeZone: TimeZone) throws(MemoryError) -> Memory {
        let shape = MemoryError("메모리 파일의 모양이 다릅니다.")
        let allowed: Set<String> = ["version", "me", "rules", "people", "projects", "terms", "asks", "muted"]
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["version"] as? Int == 1, Set(object.keys).isSubset(of: allowed)
        else { throw shape }
        let today = LocalDay(containing: now, in: timeZone)
        func day(_ value: Any?) -> LocalDay { (value as? String).flatMap(LocalDay.init) ?? today }

        var memory = Memory()
        guard let me = (object["me"] ?? [String: Any]()) as? [String: Any] else { throw shape }
        for (key, value) in me {
            guard let field = MeField(rawValue: key), let text = value as? String else { throw shape }
            memory.me[field] = text
        }
        guard let rules = (object["rules"] ?? [Any]()) as? [[String: Any]] else { throw shape }
        memory.rules = try rules.map { rule throws(MemoryError) in
            guard Set(rule.keys) == ["text", "at"], let text = rule["text"] as? String else { throw shape }
            return MemoryRule(text: text, at: day(rule["at"]))
        }
        for kind in MemoryKind.allCases {
            guard let entries = (object[kind.section] ?? [String: Any]()) as? [String: [String: Any]] else { throw shape }
            for (name, entry) in entries {
                var fields: [MemoryField: String] = [:]
                for (key, value) in entry where !["by", "at", "source"].contains(key) {
                    guard let field = MemoryField(patchName: key), let text = value as? String else { throw shape }
                    fields[field] = text
                }
                var source: Source?
                if let raw = entry["source"] {
                    guard let text = raw as? String, let named = Source(memoryName: text) else { throw shape }
                    source = named
                }
                let author: MemoryAuthor
                switch entry["by"] as? String {
                case "user": author = .user
                case "auto": author = .briefing(source: source)
                default: throw shape
                }
                memory[kind][name] = MemoryEntry(fields: fields, author: author, at: day(entry["at"]))
            }
        }
        guard let asks = (object["asks"] ?? [Any]()) as? [[String: Any]],
              let muted = (object["muted"] ?? [Any]()) as? [[String: Any]]
        else { throw shape }
        memory.asks = try asks.map { ask throws(MemoryError) in
            guard Set(ask.keys).isSubset(of: ["kind", "name", "missing", "seen", "at"]),
                  let kind = (ask["kind"] as? String).flatMap(MemoryKind.init(rawValue:)),
                  let name = ask["name"] as? String,
                  let missing = (ask["missing"] ?? [Any]()) as? [String],
                  let seen = (ask["seen"] ?? [String: Any]()) as? [String: String]
            else { throw MemoryError("확인 요청의 모양이 다릅니다.") }
            let missingFields = try missing.map { text throws(MemoryError) in
                guard let field = MemoryField(patchName: text) else { throw MemoryError("확인 요청의 모양이 다릅니다.") }
                return field
            }
            var seenFields: [MemoryField: String] = [:]
            for (key, value) in seen {
                guard let field = MemoryField(patchName: key) else { throw MemoryError("확인 요청의 모양이 다릅니다.") }
                seenFields[field] = value
            }
            let askedOn = (ask["at"] as? String).flatMap(LocalDay.init)
            let at = askedOn?.date(at: ClockTime(hour: 0, minute: 0)!, in: timeZone) ?? now
            return MemoryAsk(kind: kind, name: name, missing: missingFields, seen: seenFields, at: at)
        }
        memory.muted = try muted.map { item throws(MemoryError) in
            guard Set(item.keys) == ["kind", "name"],
                  let kind = (item["kind"] as? String).flatMap(MemoryKind.init(rawValue:)),
                  let name = item["name"] as? String
            else { throw shape }
            return MemoryTopic(kind: kind, name: name)
        }
        return try memory.validated()
    }

    private static func expandingTilde(_ path: String, home: String) -> String {
        path == "~" ? home : path.hasPrefix("~/") ? home + path.dropFirst() : path
    }
}
