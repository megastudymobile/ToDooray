// Author: JunyoungJung · 2026-12-02
import AppKit
import Briefing
import Observation
import SwiftUI

/// 처음 켜기 창 (와이어프레임 06-1). 브리핑을 처음 켤 때 한 번 연다. "브리핑 시작"을 눌러야
/// 설정이 저장되고 브리핑이 켜진다. 취소하면 아무것도 바뀌지 않는다.
@MainActor
final class OnboardingWindowController: NSObject, NSWindowDelegate {
    private let model: AppModel
    let accounts: RunnerAccounts
    /// 메일 계정이 저장돼 있고 브리핑에 포함하면 메일 줄을 켤 수 있다. 없으면 메일 줄은 잠긴다.
    private let mail: MailConnection?
    private let requestNotifications: @MainActor () async -> Bool
    private var window: NSWindow?
    /// 열려 있는 창의 값. 디버그 콘솔이 읽는다.
    private(set) var flow: OnboardingFlow?

    /// `requestNotifications`는 알림 권한을 묻고 허용됐는지 돌려준다. 앱은 `Notifier`의 권한 요청을
    /// 넘기고, 테스트와 미리 보기는 묻지 않고 false를 돌려주는 기본값을 쓴다.
    init(
        model: AppModel,
        accounts: RunnerAccounts,
        mail: MailConnection? = nil,
        requestNotifications: @escaping @MainActor () async -> Bool = { false }
    ) {
        self.model = model
        self.accounts = accounts
        self.mail = mail
        self.requestNotifications = requestNotifications
    }

    var visibleWindow: NSWindow? { window?.isVisible == true ? window : nil }

    /// 열 때마다 새로 채운다. 이미 열려 있으면 앞으로 가져오기만 한다.
    func show() {
        if let window = visibleWindow {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            return
        }
        let mailReady = mail?.isActive ?? false
        let flow = OnboardingFlow(current: model.briefing, legacy: model.briefing.onboarded ? .none : LegacyBriefing.read(), mailReady: mailReady)
        self.flow = flow
        accounts.refresh()
        let view = OnboardingView(
            flow: flow,
            accounts: accounts,
            connected: model.settings.isComplete,
            mailReady: mailReady,
            requestNotifications: requestNotifications,
            finish: { [weak self] in self?.start() },
            cancel: { [weak self] in self?.window?.close() }
        )
        let content = NSHostingController(rootView: view)
        content.sizingOptions = .preferredContentSize
        let window = NSWindow(contentViewController: content)
        window.styleMask = [.titled, .closable]
        window.title = "브리핑 켜기"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.setContentSize(content.view.fittingSize)
        window.center()
        self.window = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        flow = nil
    }

    /// "브리핑 시작". 시작할 수 없으면 아무것도 하지 않고 false.
    @discardableResult
    func start() -> Bool {
        guard let flow, flow.canStart(accounts: accounts) else { return false }
        model.setBriefing(flow.finished())
        window?.close()
        return true
    }
}

/// 알림 권한을 물은 결과.
enum NotificationAsk: Equatable {
    case notAsked
    case asking
    case granted
    case denied

    var text: String {
        switch self {
        case .notAsked: "아직 요청하지 않음"
        case .asking: "요청하는 중…"
        case .granted: "허용됨"
        case .denied: "허용되지 않음"
        }
    }
}

/// 처음 켜기 창이 고치는 값. 저장은 "브리핑 시작"에서 한 번만 한다.
@MainActor
@Observable
final class OnboardingFlow {
    var draft: BriefingSettings
    var policyAccepted = false
    var notification = NotificationAsk.notAsked
    var showsHours = false
    /// 기존 설정 파일을 가져왔거나 무시한 이유. 없으면 nil.
    let legacyNote: String?

    /// 처음 켜기를 마치지 않았고 기존 설정 파일이 있으면 그 값으로 채운다 (정한 것 2). 보관 기간은
    /// 기존 파일에 없어 지금 값을 둔다. 메일은 연결 탭에서 계정을 저장하기 전까지(`mailReady`가
    /// false면) 켤 수 없어 뺀다.
    init(current: BriefingPreferences, legacy: LegacyBriefing.ReadResult, mailReady: Bool = false) {
        switch legacy {
        case .none:
            draft = current.settings
            legacyNote = nil
        case .imported(var settings):
            settings.retention = current.settings.retention
            if !mailReady { settings.realtime.sources.remove(.mail) }
            draft = settings
            legacyNote = "기존 브리핑 설정 파일에서 값을 가져왔습니다."
        case .ignored(let reason):
            draft = current.settings
            legacyNote = reason
        }
    }

    /// 고른 계정으로 실행할 수 있어야 시작한다.
    func canStart(accounts: RunnerAccounts) -> Bool {
        policyAccepted && accounts.status(draft.realtime.runner)?.isLoggedIn == true
    }

    /// 고른 실행기가 로그인되어 있지 않고 다른 실행기는 로그인되어 있으면 그쪽으로 바꾼다.
    func pickLoggedInRunner(_ accounts: RunnerAccounts) {
        guard accounts.status(draft.realtime.runner)?.isLoggedIn != true,
              let other = RunnerName.allCases.first(where: { accounts.status($0)?.isLoggedIn == true })
        else { return }
        draft.realtime.runner = other
    }

    func finished() -> BriefingPreferences {
        BriefingPreferences(enabled: true, onboarded: true, settings: draft)
    }
}

struct OnboardingView: View {
    @Bindable var flow: OnboardingFlow
    let accounts: RunnerAccounts
    /// Dooray 토큰과 웹 주소가 있는지.
    let connected: Bool
    /// 연결 탭에 메일 계정이 저장돼 있고 브리핑에 포함하는지.
    let mailReady: Bool
    let requestNotifications: @MainActor () async -> Bool
    let finish: () -> Void
    let cancel: () -> Void

    /// 로그인된 AI 계정이 없으면 1번만 보이고 나머지는 잠근다.
    private var locked: Bool { !accounts.hasLoggedInRunner }

    var body: some View {
        // 16과 20은 디자인시스템 간격 토큰에 없어 와이어프레임(06-1) 값을 그대로 쓴다.
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: DS.Space.s4) {
                Text("브리핑 켜기").font(DS.Typography.titleLarge)
                Text("네 가지만 확인하면 시작합니다. 나중에 설정에서 모두 바꿀 수 있습니다.")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.labelSecondary)
            }

            accountStep
            // 계정을 확인한 뒤에도 로그인된 계정이 없으면 2~4단계를 한 칸으로 접는다(와이어프레임 06-1의 6).
            // 확인하는 동안에는 접지 않아, 로그인된 계정이 있는 보통의 경우 창 크기가 바뀌지 않는다.
            if locked && !accounts.isChecking {
                lockedSteps.opacity(Self.lockedOpacity)
            } else {
                Group {
                    sourcesStep
                    hoursStep
                    notificationStep
                }
                .disabled(locked)
                .opacity(locked ? Self.lockedOpacity : 1)
            }

            VStack(alignment: .leading, spacing: DS.Space.s14) {
                Toggle(isOn: $flow.policyAccepted) {
                    Text("Dooray와 Slack의 업무 내용이 선택한 AI 서비스로 전송된다는 점을 알고 있고, 회사 정책에서 허용하는지 확인했습니다.")
                        .fixedSize(horizontal: false, vertical: true)
                }
                .toggleStyle(.checkbox)
                .disabled(locked)
                .opacity(locked ? Self.lockedOpacity : 1)

                HStack(spacing: DS.Space.s8) {
                    if !flow.canStart(accounts: accounts) {
                        Text(locked ? "AI 계정에 로그인해야 시작할 수 있습니다" : "위 항목에 체크해야 시작할 수 있습니다")
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Palette.labelSecondary)
                    }
                    Spacer()
                    Button("취소", role: .cancel, action: cancel).keyboardShortcut(.cancelAction)
                    Button("브리핑 시작", action: finish)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!flow.canStart(accounts: accounts))
                }
            }
        }
        .padding(20)
        .frame(width: 480)
        .onChange(of: accounts.statuses) { flow.pickLoggedInRunner(accounts) }
        .sheet(isPresented: $flow.showsHours) {
            HoursSheet(
                hours: flow.draft.workHours,
                interval: flow.draft.fullIntervalHours,
                onSave: { hours in
                    flow.draft.workHours = hours
                    flow.showsHours = false
                },
                onCancel: { flow.showsHours = false }
            )
        }
    }

    /// 잠긴 단계의 흐림. 디자인시스템 Checkbox의 비활성 값(.45)과 같다.
    private static let lockedOpacity = 0.45

    /// 로그인된 계정이 없을 때 2~4단계 자리에 놓는 한 칸.
    private var lockedSteps: some View {
        step("2 · 읽을 곳 · 3 · 업무 시간과 주기 · 4 · 알림") {
            Text("잠김 · 로그인된 계정이 생기면 풀림")
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Palette.labelSecondary)
        } note: {
            nil
        }
    }

    // MARK: 1 · AI 계정

    private var accountStep: some View {
        step("1 · 브리핑을 실행할 AI 계정") {
            if locked && !accounts.isChecking {
                installGuide
            } else {
                Picker("AI 계정", selection: $flow.draft.realtime.runner) {
                    ForEach(RunnerName.allCases, id: \.self) { name in
                        HStack {
                            Text(BriefingText.runnerName(name))
                            Spacer()
                            Text(BriefingText.loginStatus(accounts.status(name))).foregroundStyle(DS.Palette.labelSecondary)
                        }
                        .tag(name)
                    }
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
            }
        } note: {
            "브리핑을 실행할 때마다 이 계정의 사용량을 씁니다."
        }
    }

    private var installGuide: some View {
        VStack(alignment: .leading, spacing: DS.Space.s6) {
            ForEach(RunnerName.allCases, id: \.self) { name in
                HStack {
                    Text(BriefingText.runnerName(name))
                    Spacer()
                    Text(BriefingText.loginStatus(accounts.status(name))).foregroundStyle(DS.Palette.labelSecondary)
                }
            }
            Divider()
            Text("Claude Code(claude) 또는 Codex CLI(codex)를 설치하고 터미널에서 로그인해 주세요. ChatGPT 앱에 들어 있는 Codex도 쓸 수 있습니다.")
                .font(DS.Typography.caption)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(RunnerName.allCases, id: \.self) { name in
                Text(BriefingText.loginCommand(name)).font(DS.Typography.code).textSelection(.enabled)
            }
            HStack {
                Spacer()
                Button("다시 확인") { accounts.refresh() }
            }
        }
    }

    // MARK: 2 · 읽을 곳

    private var sourcesStep: some View {
        step("2 · 읽을 곳") {
            VStack(alignment: .leading, spacing: DS.Space.s6) {
                sourceRow("Dooray 업무", .task)
                sourceRow("Dooray 메신저", .chat)
                HStack {
                    Text("Slack")
                    Spacer()
                    // 두 실행기 모두 자기 계정의 Slack 연결로 읽는다(2026-12-02 확인). Codex는 ChatGPT
                    // 계정에 연결한 Slack 앱을 쓴다. 연결 여부는 연결 탭의 "지금 확인"이 실제로 묻는다.
                    Text(flow.draft.slack.reads(with: flow.draft.realtime.runner)
                         ? "브리핑할 때 \(BriefingText.runnerName(flow.draft.realtime.runner)) 계정의 Slack 연결로 읽음"
                         : "Codex로는 읽지 않음 · 연결 탭에서 켤 수 있음")
                        .foregroundStyle(DS.Palette.labelSecondary)
                }
                HStack {
                    if mailReady {
                        Toggle("Dooray 메일", isOn: sourceBinding(.mail))
                    } else {
                        Toggle("Dooray 메일", isOn: .constant(false)).disabled(true)
                    }
                    Spacer()
                    Text(mailReady ? "연결 탭의 메일 계정으로 읽음" : "연결 탭에서 메일 계정 필요").foregroundStyle(DS.Palette.labelSecondary)
                }
            }
            .toggleStyle(.checkbox)
        } note: {
            nil
        }
    }

    private func sourceBinding(_ source: RealtimeSource) -> Binding<Bool> {
        Binding(
            get: { flow.draft.realtime.sources.contains(source) },
            set: { on in
                if on { flow.draft.realtime.sources.insert(source) } else { flow.draft.realtime.sources.remove(source) }
            }
        )
    }

    private func sourceRow(_ title: String, _ source: RealtimeSource) -> some View {
        HStack {
            Toggle(title, isOn: sourceBinding(source))
            Spacer()
            Text(connected ? "연결됨" : "연결 탭에서 토큰 필요").foregroundStyle(DS.Palette.labelSecondary)
        }
    }

    // MARK: 3 · 업무 시간과 주기

    private var hoursStep: some View {
        step("3 · 업무 시간과 주기") {
            // 상자 안 간격은 다른 단계와 같은 6이다(와이어프레임 06-1).
            VStack(alignment: .leading, spacing: DS.Space.s6) {
                HStack(alignment: .firstTextBaseline, spacing: DS.Space.s8) {
                    VStack(alignment: .leading, spacing: DS.Space.s2) {
                        Text(BriefingText.hoursLines(flow.draft.workHours).joined(separator: " · ")).monospacedDigit()
                        Text("전체 브리핑 \(BriefingText.intervalName(flow.draft.fullIntervalHours))마다 · 실시간 감시 \(flow.draft.realtime.enabled ? "켬" : "끔")")
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Palette.labelSecondary)
                    }
                    Spacer()
                    Button("바꾸기") { flow.showsHours = true }
                }
                Toggle("새 요청을 감지하면 바로 브리핑", isOn: $flow.draft.realtime.enabled)
                    .toggleStyle(.checkbox)
                if let note = flow.legacyNote {
                    Text(note).font(DS.Typography.caption).foregroundStyle(DS.Palette.labelSecondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        } note: {
            "업무 시간 밖에는 조회도 알림도 하지 않습니다."
        }
    }

    // MARK: 4 · 알림

    private var notificationStep: some View {
        step("4 · 알림") {
            HStack(spacing: DS.Space.s8) {
                VStack(alignment: .leading, spacing: DS.Space.s2) {
                    Text("macOS 알림 권한")
                    Text(flow.notification.text).font(DS.Typography.caption).foregroundStyle(DS.Palette.labelSecondary)
                }
                Spacer()
                Button("알림 허용") {
                    flow.notification = .asking
                    Task {
                        flow.notification = await requestNotifications() ? .granted : .denied
                    }
                }
                .disabled(flow.notification == .asking || flow.notification == .granted)
            }
        } note: {
            "허용하지 않아도 브리핑은 창에 쌓입니다. 여기서 누를 때에만 권한을 요청합니다."
        }
    }

    // MARK: 모양

    private func step(
        _ title: String,
        @ViewBuilder content: () -> some View,
        note: () -> String?
    ) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s6) {
            Text(title).font(DS.Typography.captionStrong).foregroundStyle(DS.Palette.labelSecondary)
            content()
                .padding(DS.Space.s10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(DS.Palette.windowBg, in: RoundedRectangle(cornerRadius: DS.Radius.row))
                // 디자인시스템의 `divider` 색은 DS.Palette에 없어 시스템 구분선 색을 그대로 쓴다.
                .overlay(RoundedRectangle(cornerRadius: DS.Radius.row).strokeBorder(.separator))
            if let note = note() {
                // 꼬리말은 11pt(`small`)다. 예전의 `.caption`은 macOS에서 10pt라 와이어프레임보다 작았다.
                Text(note).font(DS.Typography.small).foregroundStyle(DS.Palette.labelSecondary)
            }
        }
    }
}
