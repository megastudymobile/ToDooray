// Author: JunyoungJung · 2026-12-02
import Foundation
import Testing
@testable import DooraySync

/// `fixtures/mail/*.eml`의 MIME 해석. 메일 내용은 지어낸 것이다.
@Suite struct MIMETextTests {
    private func eml(_ name: String) throws -> [UInt8] {
        [UInt8](try Data(contentsOf: mailFixtures.appending(path: name)))
    }

    private func body(_ name: String, rawTruncated: Bool = false) throws -> MailBody {
        MIMEText.body(uid: "1", raw: try eml(name), rawTruncated: rawTruncated)
    }

    private func header(_ name: String, _ field: String) throws -> String {
        MIMEText.header(Array((Entity(try eml(name)).headers[field] ?? "").utf8))
    }

    @Test func eucKRSubjectAndBase64Body() throws {
        #expect(try header("euckr-subject.eml", "subject") == "[공지] 12월 정기 점검 안내")
        #expect(try header("euckr-subject.eml", "from") == "김예시 <sender@example.com>")
        let mail = try body("euckr-subject.eml")
        #expect(mail.text == "안녕하세요. 예시팀 김예시입니다.\n12월 5일(토) 02:00~04:00 정기 점검이 있습니다.\n점검 중에는 접속할 수 없습니다.")
        #expect(mail.fromHTML == false)
        #expect(mail.truncated == false)
    }

    @Test func quotedPrintableBody() throws {
        #expect(try header("quoted-printable.eml", "subject") == "기획서 검토 요청")
        #expect(try header("quoted-printable.eml", "from") == "박팀장 <lead@example.com>")
        let mail = try body("quoted-printable.eml")
        #expect(mail.text == "검토 요청드립니다. 첨부한 기획서의 3장 일정표를 확인하시고 금요일까지 의견을 주세요. 가능하면 회의 전에 정리해 주시면 좋겠습니다.\n감사합니다.")
    }

    @Test func htmlOnlyMailKeepsVisibleTextOnly() throws {
        let mail = try body("html-only.eml")
        #expect(mail.fromHTML)
        #expect(mail.text == """
        배포 일정 변경 안내
        배포가 12/9(수) 15:00로 바뀌었습니다. 확인 부탁드립니다.
        결재 문서 바로가기 & 회신
        항목 값
        """)
        for hidden in ["https://", "secret-token", "숨은 제목", "tracking", "주석", "color", "로고"] {
            #expect(!mail.text.contains(hidden), "\(hidden)")
        }
    }

    @Test func multipartSkipsAttachmentsAndPrefersPlainText() throws {
        let mail = try body("multipart-attachment.eml")
        #expect(mail.text == "재현 결과를 공유드립니다.\n로그인 화면에서 두 번째 시도에 오류가 납니다.")
        #expect(mail.fromHTML == false)
        #expect(!mail.text.contains("첨부한 텍스트"))
        #expect(!mail.text.contains("PDF"))
    }

    @Test func eightBitKoreanBodyWithCharsetAlias() throws {
        #expect(try header("euckr-8bit.eml", "subject") == "주간 보고")
        #expect(try body("euckr-8bit.eml").text == "이번 주 진행 상황을 보고드립니다.")
    }

    @Test func multipartCutBySizeLimitStillReadsFirstPart() throws {
        let full = try eml("multipart-attachment.eml")
        // 첨부 중간에서 자른다. 맺는 구분 줄이 없다.
        let cut = Array(full.prefix(full.count - 300))
        let mail = MIMEText.body(uid: "1", raw: cut, rawTruncated: true)
        #expect(mail.text.hasPrefix("재현 결과를 공유드립니다."))
        #expect(mail.truncated)
    }

    @Test func longBodyIsCappedAt2800Characters() {
        let raw = Array(("Subject: long\r\nContent-Type: text/plain; charset=utf-8\r\n\r\n" + String(repeating: "가", count: 3_000)).utf8)
        let mail = MIMEText.body(uid: "1", raw: raw, rawTruncated: false)
        #expect(mail.text.count == MailBody.characterLimit)
        #expect(mail.truncated)
    }

    @Test func encodedWords() {
        // 인코딩 낱말 사이의 공백은 지우고, 보통 글과의 사이는 둔다.
        #expect(MIMEText.decodeWords("=?UTF-8?Q?a_b?= =?UTF-8?Q?c?=") == "a bc")
        #expect(MIMEText.decodeWords("Re: =?utf-8?B?7ZmV7J24?= 부탁") == "Re: 확인 부탁")
        #expect(MIMEText.decodeWords("=?UTF-8*ko?Q?=ED=99=95?=") == "확")
        #expect(MIMEText.decodeWords("plain subject") == "plain subject")
        // 깨진 낱말은 그대로 둔다.
        #expect(MIMEText.decodeWords("=?utf-8?X?abc?=") == "=?utf-8?X?abc?=")
    }

    @Test func charsetFallbacks() {
        let euckr = [UInt8](Data(base64Encoded: "x9Gxub7u")!) // "한국어" EUC-KR
        #expect(MIMEText.decode(euckr, charset: nil) == "한국어")
        #expect(MIMEText.decode(euckr, charset: "EUC-KR") == "한국어")
        #expect(MIMEText.decode(Array("한국어".utf8), charset: "euc-kr") == "한국어")
        // 크기 한도로 끝 글자가 반만 왔다.
        #expect(MIMEText.decode(Array(Array("한국어".utf8).dropLast()), charset: nil) == "한국")
        #expect(MIMEText.decode(Array("café".utf8), charset: "unknown-charset") == "café")
    }

    @Test func htmlEntitiesAndQuotedAttributes() {
        #expect(MIMEText.visibleText("<p title=\"a > b\">x &#54620;&#xAD6D; &lt;y&gt; &unknown;</p>") == "x 한국 <y> &unknown;")
        #expect(MIMEText.visibleText("<SCRIPT>alert(1)</SCRIPT>보임<br>다음") == "보임\n다음")
    }
}

/// IMAP 비밀번호의 키체인 항목. 테스트마다 버리는 서비스 이름을 쓴다.
@Suite struct MailPasswordStoreTests {
    @Test func roundTrip() throws {
        let store = MailPasswordStore(service: "ToDooray.tests.mail.\(UUID().uuidString)")
        defer { try? store.delete() }
        #expect(store.read() == nil)

        try store.save(MailPassword("first-fixture")!)
        #expect(store.read()?.reveal() == "first-fixture")

        try store.save(MailPassword("second fixture \"quoted\"")!)
        #expect(store.read()?.reveal() == "second fixture \"quoted\"")

        try store.delete()
        #expect(store.read() == nil)
        // 없는 항목을 지워도 성공이다.
        try store.delete()
    }
}
