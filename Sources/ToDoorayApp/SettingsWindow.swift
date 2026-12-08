import AppKit
import Briefing
import ServiceManagement
import SwiftUI

/// 설정 탭. raw value는 디버그 콘솔이 받는 이름이다.
enum SettingsTab: String {
    case connect
    case filter
    case briefing
}

/// 어느 설정 탭을 골랐는지. `show(tab:)`이 바꿀 수 있도록 뷰 밖에 둔다.
@MainActor
@Observable
final class SettingsTabSelection {
    var tab = SettingsTab.connect
    /// 브리핑 탭의 요일별 시간 시트가 떠 있는지.
    var showsHours = false
    /// 브리핑 탭의 높이. 내용이 더 길면 탭 안에서 스크롤한다. 디버그 콘솔이 늘려 탭 전체를 한 장에
    /// 저장한다.
    var briefingFormHeight: CGFloat = 640
    /// 연결 탭의 높이. Slack 구획이 더해져 내용이 화면보다 길 수 있어 브리핑 탭처럼 탭 안에서
    /// 스크롤한다. 디버그 콘솔의 `settings height`가 함께 바꾼다.
    var connectFormHeight: CGFloat = 640
    /// 기존 브리핑의 실시간 감시 LaunchAgent가 있는지. 창을 열 때마다 다시 본다.
    var hasOldWatcher = false
}

/// 브리핑 탭이 쓰는 것. 앱이 한 번 만들어 넘긴다.
struct BriefingTabContext {
    let accounts: RunnerAccounts
    let retention: RetentionEditor
    let openOnboarding: () -> Void
    /// 연결 탭의 Slack 상태.
    let slack: SlackConnection
    /// 연결 탭의 메일 계정. 브리핑 탭의 실시간 감시 "메일"도 이것을 본다.
    let mail: MailConnection
    /// 실시간 브리핑의 Jev 판정 키와 토글.
    let jev: JevConnection
    /// "메모리 보기".
    var openMemory: () -> Void = {}
}

@MainActor
final class SettingsWindowController {
    private let model: AppModel
    let briefing: BriefingTabContext
    let selection = SettingsTabSelection()
    private var window: NSWindow?

    init(model: AppModel, briefing: BriefingTabContext) {
        self.model = model
        self.briefing = briefing
    }

    var visibleWindow: NSWindow? { window?.isVisible == true ? window : nil }

    /// 설정 창에 붙어 있는 시트(요일별 시간, 확인 창).
    var visibleSheet: NSWindow? { visibleWindow?.attachedSheet }

    /// `tab`으로 창을 연다. `tab`이 nil이면 마지막에 보던 탭으로 연다.
    func show(tab: SettingsTab? = nil) {
        if let tab { selection.tab = tab }
        selection.hasOldWatcher = LegacyBriefing.hasOldWatcher()
        model.reloadMilestones()
        // 오늘 브리핑이 Slack을 읽지 못했으면 연결 탭의 상태를 "인증 필요"로 바꾼다.
        Task { [briefing] in await briefing.slack.refreshFromBriefings() }
        let window = self.window ?? makeWindow()
        self.window = window
        // An accessory app's text fields get key focus only once the app is active.
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let content = NSHostingController(rootView: SettingsView(
            model: model,
            selection: selection,
            briefing: briefing
        ))
        // 고른 탭을 따라가므로, 탭이 바뀌면 창이 커질 뿐 아니라 작아지기도 한다.
        content.sizingOptions = .preferredContentSize
        let window = NSWindow(contentViewController: content)
        window.styleMask = [.titled, .closable]
        window.title = "ToDooray 설정"
        window.isReleasedWhenClosed = false
        // SwiftUI sizes the window a moment after it appears, which is too late to center it.
        window.setContentSize(content.view.fittingSize)
        window.center()
        return window
    }
}

struct SettingsView: View {
    let model: AppModel
    @Bindable var selection: SettingsTabSelection
    let briefing: BriefingTabContext

    @State private var draft = SettingsDraft()
    @State private var saveMessage: String?
    @State private var launchAtLogin = LaunchAtLogin.isEnabled
    @State private var loginItemMessage: String?

    var body: some View {
        // 와이어프레임 03-1: 위 가운데 세그먼트, 그 아래 탭 내용, 맨 아래 버전 줄. 탭 상자는 없다.
        // 창·제목 줄·구획 색은 시스템 grouped Form이 칠한다(브리핑 이전 v1.1.1과 같은 테마).
        // 세그먼트와 버전 줄은 Form의 위아래 여백(safe area)에 두어 Form과 같은 바탕 위에 놓는다.
        selectedForm
            .safeAreaInset(edge: .top, spacing: 0) {
                Picker("설정 탭", selection: $selection.tab) {
                    Text("연결").tag(SettingsTab.connect)
                    Text("표시할 업무").tag(SettingsTab.filter)
                    Text("브리핑").tag(SettingsTab.briefing)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .padding(.top, DS.Space.s12)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VersionLine(model: model)
            }
            .frame(width: 440)
            .onAppear(perform: showStoredSettings)
    }

    @ViewBuilder
    private var selectedForm: some View {
        switch selection.tab {
        case .connect:
            connectForm
        case .filter:
            filterForm
        case .briefing:
            BriefingSettingsForm(
                model: model,
                accounts: briefing.accounts,
                retention: briefing.retention,
                selection: selection,
                openOnboarding: briefing.openOnboarding,
                mail: briefing.mail,
                jev: briefing.jev,
                openMemory: briefing.openMemory
            )
        }
    }

    private var connectForm: some View {
        Form {
            ReadSourcesSection(model: model, slack: briefing.slack, mail: briefing.mail)

            Section {
                SecureField(
                    "개인 API 토큰",
                    text: $draft.token,
                    prompt: Text(model.settings.token == nil ? "Dooray에서 발급한 토큰" : "저장됨")
                )
                TextField("Dooray 웹 주소", text: $draft.webAddress, prompt: Text("회사이름.dooray.com"))
                TextField("API 주소", text: $draft.apiBase, prompt: Text(Settings.defaultAPIBase.absoluteString))
            } header: {
                Text("Dooray")
            } footer: {
                HStack {
                    Text("토큰은 이 Mac의 키체인에만 저장합니다.")
                    Spacer()
                    Link("토큰 발급 페이지 열기", destination: Settings.tokenPage(webBase: model.settings.webBase))
                }
            }

            Section {
                Toggle("로그인 시 실행", isOn: Binding(get: { launchAtLogin }, set: setLaunchAtLogin))
                if let loginItemMessage {
                    HStack {
                        Text(loginItemMessage).font(DS.Typography.caption).foregroundStyle(DS.Palette.labelSecondary)
                        Spacer()
                        Button("로그인 항목 열기") { SMAppService.openSystemSettingsLoginItems() }
                    }
                }
            }

            Section {
                HStack {
                    Text(saveMessage ?? status).font(DS.Typography.caption).foregroundStyle(DS.Palette.labelSecondary)
                    Spacer()
                    Button("저장", action: save).keyboardShortcut(.defaultAction)
                }
            }

            MailSection(mail: briefing.mail)

            SlackSection(model: model, slack: briefing.slack)
        }
        .formStyle(.grouped)
        .frame(height: selection.connectFormHeight)
    }

    private var filterForm: some View {
        Form {
            FilterSection(model: model)
            StaleOverdueSection(model: model)
            HiddenTasksSection(model: model)
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var status: String {
        switch model.state {
        case .needsSetup: "토큰과 웹 주소를 입력해 주세요"
        case .loading: "확인 중…"
        case .loaded(let snapshot) where model.filter.isActive:
            "연결됨 · 업무 \(snapshot.tasks.count)건 중 \(model.filter.apply(snapshot.tasks).visible.count)건 표시"
        case .loaded(let snapshot): "연결됨 · 업무 \(snapshot.tasks.count)건"
        case .stale(_, let error), .failed(let error): Copy.failure(error)
        case .authFailed: Copy.authFailed
        }
    }

    private func showStoredSettings() {
        draft = SettingsDraft(
            token: "",
            webAddress: (model.settings.webBase ?? Settings.defaultWebBase).absoluteString,
            apiBase: model.settings.apiBase.absoluteString
        )
        loginItemMessage = LaunchAtLogin.needsApproval ? "시스템 설정에서 허용해 주세요" : nil
    }

    private func save() {
        do throws(AppModel.SaveError) {
            try model.save(draft)
            saveMessage = nil
            showStoredSettings()
        } catch {
            saveMessage = switch error {
            case .invalid(.tokenMissing): "토큰을 입력해 주세요"
            case .invalid(.tokenMalformed): "토큰에 공백이나 줄바꿈이 들어 있어요"
            case .invalid(.webAddressInvalid): "웹 주소를 확인해 주세요. 예: 회사이름.dooray.com"
            case .invalid(.apiBaseInvalid): "API 주소는 https로 시작해야 해요"
            case .keychain(let status): "키체인에 저장하지 못했어요 (\(status))"
            }
        }
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            try LaunchAtLogin.set(on)
            loginItemMessage = LaunchAtLogin.needsApproval ? "시스템 설정에서 허용해 주세요" : nil
        } catch {
            loginItemMessage = "로그인 항목을 바꾸지 못했어요"
        }
        launchAtLogin = LaunchAtLogin.isEnabled
    }
}

private struct VersionLine: View {
    let model: AppModel

    var body: some View {
        HStack {
            if let version = model.currentVersion {
                Text("버전 \(version.description)").foregroundStyle(DS.Palette.labelSecondary)
            }
            Spacer()
            if let release = model.update.release {
                Button("새 버전 \(release.version.description) 받기") { NSWorkspace.shared.open(release.downloadURL) }
                    .controlSize(.small)
            }
        }
        .font(DS.Typography.caption)
        // Room for the button, so the window keeps its height when an update shows up.
        .frame(minHeight: 20)
        .padding(.horizontal, DS.Space.s20)
        .padding(.top, DS.Space.s8)
        .padding(.bottom, DS.Space.s16)
        .frame(width: 440)
        // 스크롤하는 Form 내용이 이 줄 밑으로 비쳐 글자가 겹치지 않게, grouped Form과 같은 창 바탕색으로 덮는다.
        .background(DS.Palette.windowBg)
    }
}

private struct FilterSection: View {
    let model: AppModel

    private static let listHeight: CGFloat = 300

    var body: some View {
        let choices = model.filterChoices
        Section {
            Toggle(isOn: Binding(
                get: { model.filter.directOnly },
                set: { on in update { $0.directOnly = on } }
            )) {
                Text("나에게 직접 지정된 업무만")
                Text("그룹을 통해 지정된 업무를 숨겨요.")
            }
            Toggle("모든 프로젝트 보기", isOn: Binding(
                get: { model.filter.projects == nil },
                set: { showAll in update { $0 = showAll ? TaskFilter(directOnly: $0.directOnly) : $0.pickingEvery(choices) } }
            ))
            Group {
                if choices.isEmpty {
                    Text("업무를 불러오면 프로젝트가 여기에 보여요")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Palette.labelSecondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        // With every project shown, the list shows what "모든 프로젝트 보기" means: everything checked.
                        FilterList(
                            choices: choices,
                            filter: model.filter.projects == nil ? model.filter.pickingEvery(choices) : model.filter,
                            milestoneLoads: model.milestoneLoads,
                            update: model.setFilter,
                            loadMilestones: { model.loadMilestones(of: $0) }
                        )
                        .disabled(model.filter.projects == nil)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .frame(height: Self.listHeight)
        } header: {
            Text("표시할 업무")
        } footer: {
            Text("체크한 프로젝트와 단계의 업무만 메뉴 막대와 패널에 보여요. 바로 적용돼요.")
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func update(_ change: (inout TaskFilter) -> Void) {
        var next = model.filter
        change(&next)
        model.setFilter(next)
    }
}

private struct FilterList: View {
    let choices: [ProjectChoice]
    let filter: TaskFilter
    let milestoneLoads: [String: AppModel.MilestoneLoad]
    let update: (TaskFilter) -> Void
    let loadMilestones: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s6) {
            ForEach(choices) { project in
                let selection = filter.projects?[project.id]
                Toggle(isOn: binding(selection != nil) { $0.setProject(project, picked: $1) }) {
                    counted(project.code, project.taskCount)
                }
                if let selection {
                    VStack(alignment: .leading, spacing: DS.Space.s6) {
                        Toggle("모든 단계", isOn: binding(selection.milestones == nil) {
                            $0.setEveryMilestone(of: project, picked: $1)
                            if !$1 { loadMilestones(project.id) }
                        })
                        if let milestones = selection.milestones {
                            Group {
                                ForEach(project.milestones, id: \.self) { item in
                                    Toggle(isOn: binding(milestones.admits(item.milestone)) {
                                        $0.setMilestone(item.milestone, of: project, picked: $1)
                                    }) {
                                        counted(item.name, item.taskCount)
                                    }
                                }
                                loadStatus(of: project)
                            }
                            .padding(.leading, DS.Space.s20)
                        }
                    }
                    .padding(.leading, DS.Space.s20)
                }
            }
        }
        .toggleStyle(.checkbox)
    }

    @ViewBuilder
    private func loadStatus(of project: ProjectChoice) -> some View {
        switch milestoneLoads[project.id] {
        case .loading:
            Text("단계 불러오는 중…").font(DS.Typography.caption).foregroundStyle(DS.Palette.labelSecondary)
        case .failed:
            HStack {
                Text("단계를 불러오지 못했어요").font(DS.Typography.caption).foregroundStyle(DS.Palette.labelSecondary)
                Button("다시 시도") { loadMilestones(project.id) }.controlSize(.small)
            }
        case .loaded, nil:
            EmptyView()
        }
    }

    private func counted(_ name: String, _ count: Int) -> Text {
        count == 0 ? Text(name) : Text(name) + Text("  \(count)건").foregroundStyle(DS.Palette.labelSecondary)
    }

    private func binding(_ isOn: Bool, _ change: @escaping (inout TaskFilter, Bool) -> Void) -> Binding<Bool> {
        Binding(
            get: { isOn },
            set: { on in
                var next = filter
                change(&next, on)
                update(next)
            }
        )
    }
}

/// Read from the system every time and never copied into UserDefaults, so a change made in
/// System Settings shows up here.
enum LaunchAtLogin {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }
    static var needsApproval: Bool { SMAppService.mainApp.status == .requiresApproval }

    static func set(_ on: Bool) throws {
        if on {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}
