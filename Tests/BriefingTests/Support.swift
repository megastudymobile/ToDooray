// Author: JunyoungJung · 2026-12-02
import Foundation
import Testing
@testable import Briefing

let seoul = TimeZone(identifier: "Asia/Seoul")!

let fixturesRoot = URL(filePath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .appending(path: "fixtures/briefing")

func at(_ iso: String) -> Date {
    try! Date.ISO8601FormatStyle().parse(iso)
}

func day(_ text: String) -> LocalDay {
    LocalDay(text)!
}

func todo(_ refs: ItemRef..., title: String = "검토", received: String = "2026-12-02T10:00:00+09:00") -> Todo {
    Todo(refs: refs, title: title, nextAction: "답장", place: "FE", receivedAt: at(received))!
}

func briefing(_ todos: [Todo], at created: String = "2026-12-02T11:00:00+09:00") -> Briefing {
    Briefing(kind: .realtime, createdAt: at(created), runner: .claude, todos: todos, coverage: Coverage(checked: [.chat: 1]))
}

func encodeJSON(_ value: some Encodable) throws -> Data {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = [.sortedKeys]
    return try encoder.encode(value)
}

func decodeJSON<Value: Decodable>(_ type: Value.Type, from data: Data) throws -> Value {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return try decoder.decode(type, from: data)
}

func decodeJSON<Value: Decodable>(_ type: Value.Type, from text: String) throws -> Value {
    try decodeJSON(type, from: Data(text.utf8))
}
