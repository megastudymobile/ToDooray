// Author: JunyoungJung · 2026-12-02
import Briefing
import Observation
import SwiftUI

/// 보관 기간 바꾸기. 기간을 줄이면 확인을 받은 뒤 저장하고 바로 지운다 (정한 것 1).
/// 설정 탭의 선택 상자와 디버그 콘솔이 같은 길을 쓴다.
@MainActor
@Observable
final class RetentionEditor {
    struct Pending: Equatable {
        let change: RetentionChange
        /// 확인하면 지워지는 날짜. 확인 창을 띄울 때 센 것이다.
        let days: [LocalDay]
    }

    /// 확인을 기다리는 변경. 있으면 설정 탭이 확인 창을 띄운다.
    private(set) var pending: Pending?
    /// 마지막으로 지운 결과나 실패 이유.
    private(set) var message: String?

    @ObservationIgnored private let model: AppModel
    @ObservationIgnored private let store: BriefingStore
    @ObservationIgnored private let onPruned: @MainActor () async -> Void

    init(model: AppModel, store: BriefingStore, onPruned: @escaping @MainActor () async -> Void) {
        self.model = model
        self.store = store
        self.onPruned = onPruned
    }

    private var today: LocalDay { LocalDay(containing: model.now, in: .current) }

    /// 늘리거나 같으면 바로 저장한다. 줄이면 지울 날짜를 세어 확인을 기다린다.
    func request(_ retention: Retention) async {
        let change = RetentionChange(from: model.briefing.settings.retention, to: retention)
        guard change.isShrinking else {
            save(retention)
            return
        }
        // 날짜 목록을 읽지 못해도 확인은 받는다. 지우기는 확인 뒤에 저장소가 다시 판단한다.
        let available = (try? await store.availableDays()) ?? []
        pending = Pending(change: change, days: change.daysToDelete(available: available, today: today))
    }

    /// 확인 창의 "지우기". 기간을 저장한 뒤 그보다 오래된 날짜 파일을 지운다.
    func confirm() async {
        guard let pending else { return }
        self.pending = nil
        save(pending.change.to)
        do throws(BriefingStoreError) {
            let deleted = try await store.prune(keeping: pending.change.to, today: today)
            message = deleted.isEmpty ? nil : "\(deleted.count)일치 기록을 지웠습니다."
        } catch {
            message = BriefingFeed.describe(error)
        }
        await onPruned()
    }

    func cancel() {
        pending = nil
    }

    private func save(_ retention: Retention) {
        var briefing = model.briefing
        briefing.settings.retention = retention
        model.setBriefing(briefing)
    }
}

/// 설정 창의 "브리핑" 탭 (와이어프레임 5번). 값을 바꾸면 바로 저장한다. 표시할 업무 탭과 같다.
struct BriefingSettingsForm: View {
    let model: AppModel
    let accounts: RunnerAccounts
    let retention: RetentionEditor
    @Bindable var selection: SettingsTabSelection
    let openOnboarding: () -> Void
    /// 메일 계정이 저장돼 있어야 실시간 감시의 "메일"을 켤 수 있다.
    let mail: MailConnection
    /// 실시간 브리핑 구획의 Jev 판정 행.
    let jev: JevConnection
    var openMemory: () -> Void = {}

    private static let claudeModels = ["opus", "sonnet", "haiku", ""]
    private static let cooldownChoices = [3, 5, 10, 15, 30]
    private static let taskPollChoices = [5, 10, 15, 30, 60]

    private var settings: BriefingSettings { model.briefing.settings }
    private var runner: RunnerName { settings.realtime.runner }

    var body: some View {
        Form {
            Section {
                Toggle("브리핑 사용", isOn: Binding(get: { model.briefing.enabled }, set: setEnabled))
            } footer: {
                if !model.briefing.onboarded {
                    Text("처음 켤 때 AI 계정, 읽을 곳, 업무 시간, 알림을 확인합니다.")
                }
            }

            if selection.hasOldWatcher {
                oldWatcherNotice
            }

            accountSection
            hoursSection
            fullSection
            realtimeSection
            notifySection
            retentionSection
        }
        .formStyle(.grouped)
        .frame(height: selection.briefingFormHeight)
        .onAppear { accounts.refresh() }
        .onChange(of: runner, initial: true) {
            if runner == .codex { accounts.refreshCodexModels() }
        }
        .sheet(isPresented: $selection.showsHours) {
            HoursSheet(
                hours: settings.workHours,
                interval: settings.fullIntervalHours,
                onSave: { hours in
                    update { $0.workHours = hours }
                    selection.showsHours = false
                },
                onCancel: { selection.showsHours = false }
            )
        }
        .alert(
            retention.pending?.change.confirmationTitle ?? "",
            isPresented: Binding(get: { retention.pending != nil }, set: { if !$0 { retention.cancel() } }),
            presenting: retention.pending
        ) { _ in
            Button("지우기", role: .destructive) { Task { await retention.confirm() } }
            Button("취소", role: .cancel) { retention.cancel() }
        } message: { pending in
            Text(pending.change.confirmationMessage(deletingDays: pending.days.count))
        }
    }

    // MARK: 구획

    private var oldWatcherNotice: some View {
        Section {
            VStack(alignment: .leading, spacing: DS.Space.s6) {
                Label("기존 브리핑의 실시간 감시가 이 Mac에 설치되어 있습니다", systemImage: "exclamationmark.triangle")
                    .font(DS.Typography.captionStrong)
                Text("둘 다 켜 두면 같은 건을 두 번 알릴 수 있습니다. 기존 감시를 끄려면 dooray-slack-briefing 저장소 폴더에서 다음 명령을 실행하세요.")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.labelSecondary)
                Text(LegacyBriefing.turnOffCommand)
                    .font(DS.Typography.code)
                    .textSelection(.enabled)
            }
        }
    }

    private var accountSection: some View {
        Section {
            Picker("AI 계정", selection: Binding(get: { runner }, set: { new in update { $0.realtime.runner = new } })) {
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

            HStack(spacing: DS.Space.s16) {
                Picker("모델", selection: Binding(
                    get: { settings.realtime.model[runner] },
                    set: { new in update { $0.realtime.model[runner] = new } }
                )) {
                    ForEach(modelChoices, id: \.self) { Text(BriefingText.modelName($0)).tag($0) }
                }
                Picker("추론 강도", selection: Binding(
                    get: { settings.realtime.effort[runner] },
                    set: { new in update { $0.realtime.effort[runner] = new } }
                )) {
                    ForEach(Effort.choices(for: runner), id: \.self) { Text(BriefingText.effortName($0)).tag($0) }
                }
            }
        } header: {
            Text("AI 계정")
        } footer: {
            VStack(alignment: .leading, spacing: DS.Space.s4) {
                if runner == .codex {
                    switch accounts.codexModels {
                    case .loading:
                        Text("Codex 모델 목록을 불러오는 중…")
                    case .failed:
                        Text("Codex 모델 목록을 불러오지 못했습니다.")
                    case .loaded(let names) where names.isEmpty:
                        Text("선택할 수 있는 Codex 모델이 없습니다.")
                    default:
                        EmptyView()
                    }
                }
                HStack {
                    Text("로그인은 각 CLI에서 합니다. 앱은 계정 정보를 저장하지 않습니다.")
                    Spacer()
                    Button("다시 확인") {
                        accounts.refresh()
                        if runner == .codex { accounts.refreshCodexModels() }
                    }
                    .controlSize(.small)
                    .disabled(accounts.isChecking || (runner == .codex && accounts.codexModels == .loading))
                }
                HStack {
                    Text("터미널에서 `\(BriefingText.loginCommand(runner))` 실행")
                        .textSelection(.enabled)
                    Spacer()
                    // 터미널을 여는 기능은 아직 없다. 명령만 보여 준다.
                    Button("터미널에서 로그인") {}
                        .controlSize(.small)
                        .disabled(true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// 가져온 설정의 모델이나 현재 목록에서 빠진 모델도 저장된 값이면 표시한다.
    private var modelChoices: [String] {
        var choices = runner == .claude ? Self.claudeModels : [""] + accounts.codexModels.names
        let current = settings.realtime.model[runner]
        if !choices.contains(current) { choices.insert(current, at: 0) }
        return choices
    }

    private var hoursSection: some View {
        Section {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: DS.Space.s2) {
                    ForEach(BriefingText.hoursLines(settings.workHours), id: \.self) { Text($0).monospacedDigit() }
                }
                Spacer()
                Button("요일별 시간") { selection.showsHours = true }
            }
        } header: {
            Text("업무 시간")
        }
    }

    private var fullSection: some View {
        Section {
            Picker("주기", selection: Binding(
                get: { settings.fullIntervalHours },
                set: { new in update { $0.fullIntervalHours = new } }
            )) {
                ForEach(BriefingSettings.fullIntervalChoices, id: \.self) { Text(BriefingText.intervalName($0)).tag($0) }
            }
            .pickerStyle(.segmented)
        } header: {
            Text("오늘 전체 브리핑")
        } footer: {
            Text(BriefingText.runTimeSummary(settings.workHours, every: settings.fullIntervalHours))
                .monospacedDigit()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var realtimeSection: some View {
        Section {
            Toggle("새 요청을 감지하면 바로 브리핑", isOn: Binding(
                get: { settings.realtime.enabled },
                set: { on in update { $0.realtime.enabled = on } }
            ))
            HStack(spacing: DS.Space.s14) {
                Text("감시할 곳")
                Spacer()
                sourceToggle("메신저", .chat)
                sourceToggle("업무", .task)
                if mail.isActive {
                    sourceToggle("메일", .mail)
                } else {
                    Toggle("메일", isOn: .constant(false))
                        .disabled(true)
                        .help(mail.hasAccount ? "연결 탭에서 메일을 브리핑에 포함해야 함" : "연결 탭에서 메일 계정 필요")
                }
            }
            .toggleStyle(.checkbox)
            HStack(spacing: DS.Space.s16) {
                minutesPicker("다시 실행까지", choices: Self.cooldownChoices, value: \.cooldownMinutes, suffix: "")
                minutesPicker("업무 확인", choices: Self.taskPollChoices, value: \.taskPollMinutes, suffix: "마다")
            }
            JevRows(jev: jev)
        } header: {
            Text("실시간 브리핑")
        } footer: {
            VStack(alignment: .leading, spacing: DS.Space.s4) {
                Text(mail.isActive
                     ? "Slack은 감시하지 못하고, 브리핑이 실행될 때 함께 읽습니다. 메일은 업무 확인 주기마다 확인하고 새 메일마다 브리핑합니다."
                     : "Slack은 감시하지 못하고, 브리핑이 실행될 때 함께 읽습니다. 메일 감시는 연결 탭에서 메일 계정 필요.")
                Text(JevRows.note)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func sourceToggle(_ title: String, _ source: RealtimeSource) -> some View {
        Toggle(title, isOn: Binding(
            get: { settings.realtime.sources.contains(source) },
            set: { on in
                update {
                    if on { $0.realtime.sources.insert(source) } else { $0.realtime.sources.remove(source) }
                }
            }
        ))
    }

    private func minutesPicker(
        _ title: String,
        choices: [Int],
        value: WritableKeyPath<RealtimeSettings, Int>,
        suffix: String
    ) -> some View {
        let current = settings.realtime[keyPath: value]
        let all = choices.contains(current) ? choices : (choices + [current]).sorted()
        return Picker(title, selection: Binding(
            get: { current },
            set: { new in update { $0.realtime[keyPath: value] = new } }
        )) {
            ForEach(all, id: \.self) { Text(BriefingText.minutesName($0) + suffix).tag($0) }
        }
    }

    private var notifySection: some View {
        Section {
            Picker("알림 방식", selection: Binding(
                get: { settings.realtime.notify },
                set: { new in update { $0.realtime.notify = new } }
            )) {
                Text("요약 보여 주기").tag(NotifyStyle.summary)
                Text("건수만 보여 주기").tag(NotifyStyle.count)
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
        } header: {
            Text("알림")
        }
    }

    private var retentionSection: some View {
        Section {
            Picker("브리핑 보관", selection: Binding(
                get: { settings.retention },
                set: { new in Task { await retention.request(new) } }
            )) {
                ForEach(Retention.allCases, id: \.self) { Text(BriefingText.retentionChoice($0)).tag($0) }
            }
            HStack {
                Text("브리핑 메모리")
                Spacer()
                Button(MemoryCopy.open, action: openMemory)
            }
        } header: {
            Text("기록")
        } footer: {
            VStack(alignment: .leading, spacing: DS.Space.s4) {
                Text("기록은 이 Mac에만 저장하고 iCloud에 올리지 않습니다. 기간을 줄이면 그보다 오래된 기록을 바로 지웁니다.")
                if let message = retention.message {
                    Text(message)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: 저장

    /// 처음 켤 때는 처음 켜기 창을 연다. 그 창을 끝내야 켜진다.
    private func setEnabled(_ on: Bool) {
        if on, !model.briefing.onboarded {
            openOnboarding()
            return
        }
        var briefing = model.briefing
        briefing.enabled = on
        model.setBriefing(briefing)
    }

    private func update(_ change: (inout BriefingSettings) -> Void) {
        var briefing = model.briefing
        change(&briefing.settings)
        model.setBriefing(briefing)
    }
}
