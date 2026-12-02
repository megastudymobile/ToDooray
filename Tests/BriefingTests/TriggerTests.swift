// Author: JunyoungJung · 2026-12-02
import DooraySync
import Foundation
import Testing
@testable import Briefing

/// `fixtures/rules/briefing-triggers.json`의 표.
struct TriggerCase: Decodable, Sendable, CustomStringConvertible {
    struct Chat: Decodable, Sendable {
        let roomKind: String
        let sender: String
        let mine: Bool
        let text: String
    }

    struct NewTask: Decodable, Sendable {
        let roles: [String]
        let isNew: Bool
    }

    struct Comment: Decodable, Sendable {
        let roles: [String]
        let mine: Bool
        let text: String
    }

    let name: String
    let myName: String?
    let chat: Chat?
    let task: NewTask?
    let comment: Comment?
    let expect: Bool
    var description: String { name }
}

private struct TriggerFile: Decodable {
    let myName: String
    let cases: [TriggerCase]
}

private let triggerFile: TriggerFile = {
    let url = fixturesRoot.deletingLastPathComponent().appending(path: "rules/briefing-triggers.json")
    return try! JSONDecoder().decode(TriggerFile.self, from: Data(contentsOf: url))
}()

private func roles(_ names: [String]) -> Set<TaskRole> {
    Set(names.map { TaskRole(rawValue: $0)! })
}

private func change(roles names: [String], isNew: Bool, comments: [TaskComment] = []) -> TaskChange {
    TaskChange(
        id: "801", projectID: "3001", projectCode: "FE", number: 1, subject: "업무", roles: roles(names),
        authorName: "박팀장", isNew: isNew, updatedAt: at("2026-12-02T10:00:00+09:00"), dueDate: nil,
        workflowName: "진행 중", closed: false, body: nil, comments: comments
    )
}

@Suite struct TriggerTests {
    @Test(arguments: triggerFile.cases)
    func table(_ entry: TriggerCase) throws {
        let myName = entry.myName ?? triggerFile.myName
        if let chat = entry.chat {
            let kind: ChatMessage.RoomKind = chat.roomKind == "direct" ? .direct : .group
            let sender: ChatMessage.Sender = chat.sender == "bot" ? .bot : .member(name: chat.mine ? myName : "이동료", isMe: chat.mine)
            let message = ChatMessage(
                roomID: "201", id: "7001", sentAt: at("2026-12-02T10:00:00+09:00"),
                roomKind: kind, roomTitle: "", sender: sender, text: chat.text
            )
            #expect(Triggers.isTrigger(message, myName: myName) == entry.expect)
        } else if let task = entry.task {
            #expect(Triggers.isTrigger(newTask: change(roles: task.roles, isNew: task.isNew)) == entry.expect)
        } else {
            let comment = try #require(entry.comment)
            let note = TaskComment(
                postID: "801", id: "901", createdAt: at("2026-12-02T10:00:00+09:00"),
                authorName: comment.mine ? myName : "최기획", isMine: comment.mine, text: comment.text
            )
            let task = change(roles: comment.roles, isNew: false, comments: [note])
            #expect(Triggers.isTrigger(note, on: task, myName: myName) == entry.expect)
        }
    }

    @Test func refsNameTheTriggeringItems() {
        let mine = TaskComment(postID: "801", id: "902", createdAt: at("2026-12-02T10:01:00+09:00"), authorName: "김담당", isMine: true, text: "네")
        let theirs = TaskComment(postID: "801", id: "901", createdAt: at("2026-12-02T10:00:00+09:00"), authorName: "최기획", isMine: false, text: "확인")
        let scan = TaskScan(
            tasks: [change(roles: ["assignee"], isNew: true, comments: [theirs, mine])], others: [], projectCount: 1,
            issues: [], since: at("2026-12-02T09:50:00+09:00"), checkedAt: at("2026-12-02T10:05:00+09:00")
        )
        #expect(Triggers.refs(in: scan, myName: "김담당") == [.task(postID: "801"), .comment(postID: "801", commentID: "901")])
    }
}
