// Author: JunyoungJung · 2026-12-08
import Foundation

/// 패널의 우클릭 메뉴가 Dooray 업무를 고치는 호출. 앱이 Dooray에 쓰는 곳은 여기뿐이다.
/// 형식은 `docs/dooray-api.md`의 "업무 고치기"에 적었다.
extension DoorayClient {
    /// 업무의 마감을 `newDue`로 바꾼다. nil이면 마감을 없앤다. 바뀐 업무를 돌려준다.
    ///
    /// 수정 API는 업무 전체를 바꾸므로 업무를 먼저 다시 읽어 제목·본문·담당자 같은 다른 값을 그대로 채운다.
    /// 그때 읽은 마감이 `task.dueDate`와 다르면 다른 사람이 먼저 고친 것이므로 `.conflict`로 멈춘다.
    /// 보낸 뒤에는 다시 읽어 마감이 바뀌었는지 확인하고, 다르면 `.notApplied`를 던진다.
    public func changeDueDate(of task: DoorayTask, to newDue: Date?) async throws(DoorayError) -> DoorayTask {
        let endpoint = Endpoint.post(task.projectID, postID: task.id)
        let current: EditablePostDTO = try await one(endpoint)
        guard try dueDate(of: current) == task.dueDate else { throw .conflict }

        let request = try UpdatePostRequest(keeping: current, dueDate: newDue.map(wireDate))
        try await write("PUT", endpoint, json: request)

        let saved: EditablePostDTO = try await one(endpoint)
        guard try dueDate(of: saved) == newDue else { throw .notApplied }
        guard let updatedAt = parseISO8601(saved.updatedAt) else {
            throw .invalidResponse("post[\(task.id)].updatedAt")
        }
        return task.with(dueDate: newDue, updatedAt: updatedAt)
    }

    /// 업무를 완료로 바꾼다. 내 몫만이 아니라 모든 담당자의 상태가 완료로 바뀐다.
    public func markDone(_ task: DoorayTask) async throws(DoorayError) {
        try await write("POST", .setDone(task.projectID, postID: task.id))
    }

    /// 업무에 마크다운 댓글을 남긴다.
    public func addComment(to task: DoorayTask, markdown: String) async throws(DoorayError) {
        try await write("POST", .newComment(task.projectID, postID: task.id), json: NewCommentRequest(markdown: markdown))
    }

    private func dueDate(of post: EditablePostDTO) throws(DoorayError) -> Date? {
        guard let raw = post.dueDate else { return nil }
        guard let parsed = parseISO8601(raw) else { throw .invalidResponse("post.dueDate") }
        return parsed
    }

    /// `2026-12-11T18:00:00+09:00`. Dooray CLI처럼 내 시간대의 오프셋을 붙인다.
    private func wireDate(_ date: Date) -> String {
        date.formatted(Date.ISO8601FormatStyle(timeZoneSeparator: .colon, timeZone: policy.timeZone))
    }
}

extension DoorayTask {
    /// 마감을 고친 뒤의 같은 업무.
    func with(dueDate: Date?, updatedAt: Date) -> DoorayTask {
        DoorayTask(
            id: id,
            projectID: projectID,
            projectCode: projectCode,
            milestone: milestone,
            number: number,
            subject: subject,
            priority: priority,
            dueDate: dueDate,
            updatedAt: updatedAt,
            state: state,
            isDirectlyAssigned: isDirectlyAssigned
        )
    }
}
