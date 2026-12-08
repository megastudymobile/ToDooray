// Author: JunyoungJung · 2026-12-08
import DooraySync
import Foundation
import Testing
@testable import Briefing

/// `fixtures/rules/jev-judgment.json`의 두 표.
private struct JudgmentFile: Decodable, Sendable {
    struct Table<Case: Decodable & Sendable>: Decodable, Sendable {
        let cases: [Case]
    }

    let thresholds: Table<ThresholdCase>
    let routes: Table<RouteCase>
}

struct ThresholdCase: Decodable, Sendable, CustomStringConvertible {
    let name: String
    let answers: [String: Double]
    let trigger: Bool
    let runNow: Bool
    var description: String { name }

    var jevAnswers: JevAnswers {
        Dictionary(uniqueKeysWithValues: answers.map { (JevQuestion(rawValue: $0.key)!, $0.value) })
    }
}

struct RouteCase: Decodable, Sendable, CustomStringConvertible {
    struct Chat: Decodable, Sendable {
        let roomKind: String
        let sender: String
        let mine: Bool
    }

    let name: String
    let chat: Chat
    let questions: [String]?
    var description: String { name }
}

private let judgmentFile: JudgmentFile = {
    let url = fixturesRoot.deletingLastPathComponent().appending(path: "rules/jev-judgment.json")
    return try! JSONDecoder().decode(JudgmentFile.self, from: Data(contentsOf: url))
}()

@Suite struct JevJudgmentTests {
    @Test(arguments: judgmentFile.thresholds.cases)
    func thresholds(_ entry: ThresholdCase) {
        #expect(JevJudgment.isTrigger(entry.jevAnswers) == entry.trigger)
        #expect(JevJudgment.runsNow(entry.jevAnswers) == entry.runNow)
    }

    @Test(arguments: judgmentFile.routes.cases)
    func routes(_ entry: RouteCase) throws {
        // 표의 오타가 조용히 다른 방 종류로 읽히지 않게, 모르는 이름이면 실패한다.
        let kinds: [String: ChatMessage.RoomKind] = ["direct": .direct, "group": .group, "other": .other]
        let kind = try #require(kinds[entry.chat.roomKind])
        let sender: ChatMessage.Sender = entry.chat.sender == "bot" ? .bot : .member(name: entry.chat.mine ? "김담당" : "이동료", isMe: entry.chat.mine)
        let message = ChatMessage(
            roomID: "201", id: "7001", sentAt: at("2026-12-02T10:00:00+09:00"),
            roomKind: kind, roomTitle: "", sender: sender, text: "확인 부탁드립니다"
        )

        switch JevJudgment.route(for: message, myName: "김담당") {
        case .skip:
            #expect(entry.questions == nil)
        case .ask(let request):
            #expect(request.questions.map(\.rawValue) == entry.questions)
        }
    }
}
