// Author: JunyoungJung · 2026-12-02
import DooraySync
import Foundation

/// AI를 부르기 전에 앱이 새 요청을 알아보는 규칙. 기존 감시(`watch_dooray.py`)의 `chat_rule`,
/// `task_rule`, `mail_rule`을 옮겼다. 규칙에 걸린 항목이 있어야 실시간 브리핑을 실행한다.
///
/// 표 기반 테스트는 `fixtures/rules/briefing-triggers.json`을 읽는다.
public enum Triggers {
    /// 메신저: 다른 사람이 1:1로 보냈거나 내 이름·급한 낱말이 들어간 메시지. 봇 메시지는 급한
    /// 낱말이 있을 때만이고, 내 메시지는 언제나 아니다.
    public static func isTrigger(_ message: ChatMessage, myName: String) -> Bool {
        switch message.sender {
        case .bot:
            return ChatMessage.isUrgent(message.text)
        case .member(_, let isMe):
            if isMe { return false }
            return message.roomKind == .direct
                || mentions(message.text, myName: myName)
                || ChatMessage.isUrgent(message.text)
        }
    }

    /// 업무: 남이 나에게 새로 배정한 업무. 내가 등록한 업무는 내가 배정한 것이므로 뺀다.
    public static func isTrigger(newTask task: TaskChange) -> Bool {
        task.isNew && task.roles.contains(.assignee) && !task.roles.contains(.author)
    }

    /// 댓글: 내가 담당하거나 등록한 업무에 남이 단 댓글. 참조만 된 업무는 댓글이 내 이름을 부를
    /// 때만이다.
    public static func isTrigger(_ comment: TaskComment, on task: TaskChange, myName: String) -> Bool {
        if comment.isMine { return false }
        if task.roles.contains(.assignee) || task.roles.contains(.author) { return true }
        return task.roles.contains(.cc) && mentions(comment.text, myName: myName)
    }

    /// 메신저 수집 결과에서 규칙에 걸린 메시지.
    public static func refs(in scan: MessengerScan, myName: String) -> [ItemRef] {
        scan.messages
            .filter { isTrigger($0, myName: myName) }
            .map { .chat(roomID: $0.roomID, messageID: $0.id) }
    }

    /// 업무 수집 결과에서 규칙에 걸린 업무와 댓글.
    public static func refs(in scan: TaskScan, myName: String) -> [ItemRef] {
        var refs: [ItemRef] = []
        for task in scan.tasks {
            if isTrigger(newTask: task) { refs.append(.task(postID: task.id)) }
            for comment in task.comments where isTrigger(comment, on: task, myName: myName) {
                refs.append(.comment(postID: comment.postID, commentID: comment.id))
            }
        }
        return refs
    }

    /// 메일: 새 메일은 모두. 메일은 사용자가 실시간 감시할 곳에 메일을 넣었을 때만 확인하므로, 넣었다면
    /// 새 메일마다 판단을 맡긴다.
    public static func isTrigger(_ mail: MailMessage) -> Bool {
        true
    }

    /// 메일 수집 결과에서 규칙에 걸린 메일.
    public static func refs(in scan: MailScan) -> [ItemRef] {
        scan.messages
            .filter(isTrigger)
            .map { .mail(uidValidity: $0.uidValidity, uid: $0.uid) }
    }

    /// 이름을 모르면 언급 규칙은 쓰지 않는다. 빈 이름은 모든 글에 들어 있는 것으로 보이기 때문이다.
    private static func mentions(_ text: String, myName: String) -> Bool {
        !myName.isEmpty && text.contains(myName)
    }
}
