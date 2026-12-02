// Author: JunyoungJung · 2026-12-02
import SwiftUI

/// 연결 탭의 Dooray 메일 구획 (와이어프레임 6번, 인증 실패는 14번). "메일을 브리핑에 포함"은 바로
/// 저장하고, 계정 값은 "저장"을 눌러야 저장한다. "연결 확인"은 입력 중인 값으로 확인한다.
struct MailSection: View {
    let mail: MailConnection

    @State private var draft = MailDraft()
    /// 저장·확인하지 못한 이유. 상태 줄 대신 보인다.
    @State private var problem: String?

    private var authFailed: Bool {
        if case .authFailed = mail.status { true } else { false }
    }

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { mail.settings.enabled }, set: { mail.setEnabled($0) })) {
                Text("메일을 브리핑에 포함").fontWeight(.semibold)
            }
            TextField("메일 주소", text: $draft.address, prompt: Text("이름@회사.com"))
            VStack(alignment: .leading, spacing: 6) {
                LabeledContent("IMAP 비밀번호") {
                    SecureField(
                        "IMAP 비밀번호",
                        text: $draft.password,
                        prompt: Text(mail.hasPassword ? "저장됨" : "IMAP 설정에서 만든 별도 비밀번호")
                    )
                    .labelsHidden()
                    .overlay {
                        // 인증 실패는 비밀번호 칸을 점선으로 둘러 고칠 곳을 가리킨다.
                        if authFailed {
                            RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(Color.primary, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                                .padding(-3)
                                .allowsHitTesting(false)
                        }
                    }
                }
                if authFailed {
                    Text(ConnectionText.mailAuthFailed)
                        .font(.callout.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 12) {
                TextField("IMAP 서버", text: $draft.host)
                TextField("포트", text: $draft.port)
                    .frame(width: 96)
            }
            HStack {
                Text(problem ?? ConnectionText.mailDetail(mail.status, checking: mail.checking))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer()
                if mail.checking {
                    ProgressView().controlSize(.small)
                }
                Button("연결 확인", action: check)
                    .disabled(mail.checking)
                Button("저장", action: save)
            }
        } header: {
            HStack(spacing: 6) {
                Text("Dooray 메일")
            }
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text(ConnectionText.mailPasswordNote)
                Text(ConnectionText.mailReadOnlyNote)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear { draft = MailDraft(mail.settings) }
    }

    private func check() {
        do throws(MailConnection.SaveError) {
            try mail.check(draft)
            problem = nil
        } catch {
            problem = Self.describe(error)
        }
    }

    private func save() {
        do throws(MailConnection.SaveError) {
            try mail.save(draft)
            problem = nil
            draft = MailDraft(mail.settings)
        } catch {
            problem = Self.describe(error)
        }
    }

    static func describe(_ error: MailConnection.SaveError) -> String {
        switch error {
        case .invalid(.address): "메일 주소를 확인해 주세요. 예: 이름@회사.com"
        case .invalid(.passwordMissing): "IMAP 비밀번호를 입력해 주세요"
        case .invalid(.passwordMalformed): "비밀번호에 줄바꿈이나 제어 문자가 들어 있어요"
        case .invalid(.host): "IMAP 서버 주소를 확인해 주세요. 예: imap.dooray.com"
        case .invalid(.port): "포트는 1~65535 사이의 숫자예요"
        case .keychain(let status): "키체인에 저장하지 못했어요 (\(status))"
        }
    }
}

extension ConnectionText {
    /// 요약의 메일 줄.
    static func mail(hasAccount: Bool, enabled: Bool, status: MailStatus?, checking: Bool) -> Badge {
        guard hasAccount else { return Badge(label: "설정 필요", settled: false) }
        guard enabled else { return Badge(label: "사용 안 함", settled: true) }
        if checking { return Badge(label: "확인 중", settled: true) }
        return switch status {
        case nil: Badge(label: "확인 전", settled: false)
        case .connected: Badge(label: "연결됨", settled: true)
        case .authFailed: Badge(label: "인증 실패", settled: false)
        case .unreachable: Badge(label: "연결 안 됨", settled: false)
        case .failed: Badge(label: "확인 실패", settled: false)
        }
    }

    /// 메일 구획의 상태 줄. 예: `연결됨 · 받은편지함 읽기 가능 · 14:02 확인`
    static func mailDetail(_ status: MailStatus?, checking: Bool, timeZone: TimeZone = .current) -> String {
        if checking { return "확인 중…" }
        guard let status else { return "아직 확인하지 않았습니다" }
        let time = "\(clockText(status.checkedAt, timeZone)) 확인"
        return switch status {
        case .connected: "연결됨 · 받은편지함 읽기 가능 · \(time)"
        case .authFailed: "인증 실패 · IMAP 사용 설정과 비밀번호를 확인해 주세요 · \(time)"
        case .unreachable: "서버에 연결하지 못함 · 네트워크와 서버 주소를 확인해 주세요 · \(time)"
        case .failed: "확인하지 못함 · 메일 서버의 응답을 읽지 못했습니다 · \(time)"
        }
    }

    static let mailAuthFailed = "인증에 실패했습니다. Dooray 메일 설정에서 IMAP 사용이 켜져 있는지와 비밀번호를 확인해 주세요."
    static let mailPasswordNote = "Dooray 로그인 비밀번호가 아닙니다. Dooray 메일 설정에서 IMAP 사용을 켜고 만든 비밀번호를 넣습니다. 키체인에만 저장합니다."
    static let mailReadOnlyNote = "받은편지함만 읽고, 읽음 상태를 바꾸거나 메일을 보내지 않습니다."

    private static func clockText(_ date: Date, _ timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }
}
