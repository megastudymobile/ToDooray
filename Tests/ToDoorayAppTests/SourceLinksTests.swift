// Author: JunyoungJung · 2026-12-08
import Briefing
import Foundation
import Testing
@testable import ToDoorayApp

// 원문 주소: 참조 ID로 만든 웹 주소와, 메신저·Slack 웹 주소를 각 앱 주소로 바꾸기.

@Suite struct SourceLinksTests {
    private let web = URL(string: "https://example.dooray.com")!

    @Test func eachReferenceGetsItsOwnAddress() {
        #expect(SourceLinks.url(for: ItemRef("task:15")!, doorayWeb: web)?.absoluteString == "https://example.dooray.com/project/tasks/15")
        #expect(SourceLinks.url(for: ItemRef("comment:15:901")!, doorayWeb: web)?.absoluteString == "https://example.dooray.com/project/tasks/15")
        #expect(SourceLinks.url(for: ItemRef("chat:2001:3101")!, doorayWeb: web)?.absoluteString == "https://example.dooray.com/messenger/channel/2001/log/3101")
        #expect(SourceLinks.url(for: ItemRef("slack:CEXAMPLE:1764728400.000200")!, doorayWeb: nil)?.absoluteString == "https://slack.com/app_redirect?channel=CEXAMPLE")
        #expect(SourceLinks.url(for: ItemRef("mail:10:25")!, doorayWeb: web) == nil)
        #expect(SourceLinks.url(for: ItemRef("chat:2001:3101")!, doorayWeb: nil) == nil)
    }

    @Test func aMessengerAddressBecomesTheMessengerAppAddress() {
        let room = URL(string: "https://example.dooray.com/messenger/channel/2001/log/3101")!
        #expect(
            SourceLinks.messengerAppURL(for: room, memberID: "99")?.absoluteString
                == "dooray-messenger-pubo://example.dooray.com/messenger/channel/2001/log/3101?memberId=99"
        )
        #expect(SourceLinks.messengerAppURL(for: URL(string: "https://example.dooray.com/project/tasks/15")!, memberID: "99") == nil)
        #expect(SourceLinks.messengerAppURL(for: URL(string: "https://slack.com/app_redirect?channel=C1")!, memberID: "99") == nil)
    }

    @Test func aSlackAddressBecomesTheSlackAppAddress() {
        let channel = URL(string: "https://slack.com/app_redirect?channel=CEXAMPLE")!
        #expect(SourceLinks.slackAppURL(for: channel, teamID: "TEXAMPLE")?.absoluteString == "slack://channel?team=TEXAMPLE&id=CEXAMPLE")
        #expect(SourceLinks.slackAppURL(for: URL(string: "https://slack.com/app_redirect")!, teamID: "TEXAMPLE") == nil)
        #expect(SourceLinks.slackAppURL(for: URL(string: "https://example.dooray.com/messenger/channel/2001/log/3101")!, teamID: "TEXAMPLE") == nil)
    }
}
