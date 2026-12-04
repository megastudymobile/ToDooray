// Author: JunyoungJung · 2026-12-02
import Foundation
import Testing
@testable import DooraySync

@Suite struct ScanWireTests {
    private let base = URL(string: "https://api.test")!

    @Test func timeZoneOffsetSurvivesTheQuery() throws {
        let url = Endpoint.changedPosts("3000000000000000001", updatedSince: "2026-12-02T09:30:00+09:00")
            .url(base: base, page: Page(index: 0, size: 100))
        #expect(url.absoluteString.contains("updatedAt=2026-12-02T09:30:00%2B09:00"))
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(items.first { $0.name == "updatedAt" }?.value == "2026-12-02T09:30:00+09:00")
        #expect(items.first { $0.name == "order" }?.value == "-postUpdatedAt")
    }

    @Test func messengerAndCommentPaths() {
        #expect(Endpoint.channels.url(base: base, page: nil).absoluteString == "https://api.test/messenger/v1/channels")
        #expect(Endpoint.channelLogs("2000000000000000001", size: 10).url(base: base, page: nil).absoluteString
            == "https://api.test/messenger/v1/channels/2000000000000000001/logs?size=10")
        #expect(Endpoint.comments("3", postID: "5").url(base: base, page: Page(index: 0, size: 20)).absoluteString
            == "https://api.test/project/v1/projects/3/posts/5/logs?order=-createdAt&page=0&size=20")
        #expect(Endpoint.member("1").url(base: base, page: nil).absoluteString == "https://api.test/common/v1/members/1")
    }

    @Test(arguments: [
        ("<p>배포  <b>확인</b></p>\n<p>부탁&nbsp;드립니다</p>", "배포 확인 부탁 드립니다"),
        ("a &amp; b &lt;tag&gt; &#39;q&#39; &#x41;", "a & b <tag> 'q' A"),
        ("**마크다운**\n\n- 항목", "**마크다운** - 항목"),
        ("&unknown; 그대로", "&unknown; 그대로"),
        ("1 < 2 > 0", "1 0"),
        ("", ""),
    ])
    func plainTextMatchesTheCollector(markup: String, expected: String) {
        #expect(plainText(markup, limit: 700) == expected)
    }

    @Test func plainTextIsClippedAfterCollapsing() {
        let markup = "<div>" + String(repeating: "가 ", count: 800) + "</div>"
        let text = plainText(markup, limit: 700)
        #expect(text.count == 700)
        #expect(!text.contains("  "))
    }

    @Test func channelDecodingSkipsClosedRooms() throws {
        let json = """
        [
          {"id": "1", "type": "direct", "status": "normal", "displayed": true, "archivedAt": null,
           "updatedAt": "2026-12-02T01:00:00Z", "me": {"type": "member", "member": {"organizationMemberId": "9"}}},
          {"id": "2", "type": "private", "status": "normal", "archivedAt": "2026-11-01T00:00:00Z"},
          {"id": "3", "type": "private", "status": "normal", "displayed": false},
          {"id": "4", "type": "private", "status": "deleted"},
          {"id": "5", "type": "bot"},
          {"type": "private"}
        ]
        """
        let rooms = try JSONDecoder().decode([ChannelDTO].self, from: Data(json.utf8)).compactMap(\.room)
        #expect(rooms.map(\.id) == ["1", "5"])
        #expect(rooms.map(\.kind) == [.direct, .other])
        #expect(rooms.first?.me == "9")
        #expect(rooms.last?.me == nil)
    }
}
