// Author: JunyoungJung · 2026-12-02
#if DEBUG
import AppKit
import Briefing
import Foundation

// 디버그 콘솔의 메모리 명령. 명령 목록은 `DebugConsole.swift` 머리말에 있다. 버블과 창의 버튼이 부르는
// 것과 같은 길(`BriefingFeed.answer`, `MemoryFeed`)을 부른다.

extension DebugConsole {
    func handleMemory(_ arguments: String) async {
        let feed = memoryWindow.feed
        let words = arguments.split(separator: " ", maxSplits: 1).map(String.init)
        let rest = words.count == 2 ? words[1] : ""
        switch words.first {
        case nil:
            await feed.reload()
            emit(MemoryLine(feed: feed))
        case "set":
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            guard let memory = try? decoder.decode(Memory.self, from: Data(rest.utf8)) else {
                emit(Reply(type: "error", message: "usage: memory set <memory.json JSON>"))
                return
            }
            do throws(MemoryError) {
                try await feed.replace(with: memory)
            } catch {
                emit(Reply(type: "error", message: error.message))
                return
            }
            await briefingWindow.feed.reload()
            emit(MemoryLine(feed: feed))
        case "learn":
            do throws(MemoryError) {
                let proposal = try MemoryProposal(patchJSON: Data(rest.utf8))
                let result = try await feed.learn(proposal, myName: nil)
                emit(LearnedLine(result))
            } catch {
                emit(Reply(type: "error", message: error.message))
                return
            }
            await briefingWindow.feed.reload()
            emit(MemoryLine(feed: feed))
        case "open":
            if !rest.isEmpty {
                guard let kind = MemoryKind(rawValue: rest) else {
                    emit(Reply(type: "error", message: "usage: memory open [person|project|term]"))
                    return
                }
                memoryWindow.selection.tab = kind
            }
            await memoryWindow.show()
            drawn(memoryWindow.visibleWindow)
            emit(WindowEvent(name: "memory", window: memoryWindow.visibleWindow))
        case "answer":
            guard let answer = try? JSONDecoder().decode(AnswerInput.self, from: Data(rest.utf8)),
                  let kind = MemoryKind(rawValue: answer.kind)
            else {
                emit(Reply(type: "error", message: #"usage: memory answer {"kind":"person","name":"…","fields":{"team":"…"}}"#))
                return
            }
            var values: [MemoryField: String] = [:]
            for (name, value) in answer.fields {
                guard let field = MemoryField(rawValue: name) else {
                    emit(Reply(type: "error", message: "unknown field \(name)"))
                    return
                }
                values[field] = value
            }
            await briefingWindow.feed.answer(MemoryTopic(kind: kind, name: answer.name), values)
            emitBriefingWindow()
        case "mute":
            let parts = rest.split(separator: " ", maxSplits: 1).map(String.init)
            guard parts.count == 2, let kind = MemoryKind(rawValue: parts[0]) else {
                emit(Reply(type: "error", message: "usage: memory mute person|project|term <name>"))
                return
            }
            await briefingWindow.feed.mute(MemoryTopic(kind: kind, name: parts[1]))
            emitBriefingWindow()
        default:
            emit(Reply(type: "error", message: "usage: memory [set <json> | learn <json> | open [kind] | answer <json> | mute <kind> <name>]"))
        }
    }

    /// `briefing rule edit <문장>`, `briefing rule save`, `briefing rule once`.
    func handleRuleSuggestion(_ arguments: String) async {
        let feed = briefingWindow.feed
        guard feed.suggestion != nil else {
            emit(Reply(type: "error", message: "no rule suggestion: run `briefing act notTodo <ref>` first"))
            return
        }
        if arguments.hasPrefix("edit ") {
            feed.editSuggestion(String(arguments.dropFirst("edit ".count)))
        } else if arguments == "save" {
            await feed.saveSuggestion()
        } else if arguments == "once" {
            feed.dismissSuggestion()
        } else {
            emit(Reply(type: "error", message: "usage: briefing rule edit <text> | save | once"))
            return
        }
        emitBriefingWindow()
    }

    private func emitBriefingWindow() {
        let started = ContinuousClock.now
        drawn(briefingWindow.visibleWindow)
        emit(BriefingWindowEvent(feed: briefingWindow.feed, window: briefingWindow.visibleWindow, elapsed: ContinuousClock.now - started))
    }

    /// 응답 전에 그려서, 바로 뒤의 `snapshot`이 바뀐 화면을 찍게 한다.
    private func drawn(_ window: NSWindow?) {
        guard let window else { return }
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
    }
}

private struct AnswerInput: Decodable {
    let kind: String
    let name: String
    let fields: [String: String]
}

/// 저장된 메모리와 메모리 창의 요약.
private struct MemoryLine: Encodable {
    struct Page: Encodable {
        struct Entry: Encodable {
            let kind: String
            let name: String
            let detail: String
            let badge: String
        }

        let asks: [String]
        let muted: [String]
        let rules: [String]
        let counts: [String: Int]
        let entries: [Entry]
    }

    let type = "memory"
    let memory: Memory
    let page: Page
    let error: String?

    @MainActor
    init(feed: MemoryFeed) {
        memory = feed.memory
        let page = feed.page
        self.page = Page(
            asks: page.asks.map(\.line),
            muted: page.muted.map { "\($0.kind.rawValue):\($0.name)" },
            rules: page.rules.map { "\($0.number). \($0.text)" },
            counts: Dictionary(uniqueKeysWithValues: page.counts.map { ($0.key.rawValue, $0.value) }),
            entries: MemoryKind.allCases.flatMap { kind in
                (page.entries[kind] ?? []).map { Page.Entry(kind: kind.rawValue, name: $0.name, detail: $0.detail, badge: $0.badge) }
            }
        )
        error = feed.loadError
    }
}

private struct LearnedLine: Encodable {
    struct Result: Encodable {
        let learned: [String: Int]
        let keptUser: Int
        let full: Int
        let asked: [String]
        let waiting: Int
    }

    let type = "learned"
    let result: Result

    init(_ result: LearnResult) {
        self.result = Result(
            learned: Dictionary(uniqueKeysWithValues: result.learned.map { ($0.key.rawValue, $0.value) }),
            keptUser: result.keptUser, full: result.full, asked: result.asked, waiting: result.waiting
        )
    }
}
#endif
