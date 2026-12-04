// Author: JunyoungJung · 2026-12-02
import Briefing
import SwiftUI

/// 연결 탭 맨 위의 "브리핑이 읽는 곳" (와이어프레임 6번). 출처마다 무엇으로 읽는지와 지금 상태를 보인다.
struct ReadSourcesSection: View {
    let model: AppModel
    let slack: SlackConnection
    let mail: MailConnection

    var body: some View {
        let settings = model.briefing.settings
        let runner = settings.realtime.runner
        let dooray = ConnectionText.dooray(model.state)
        Section("브리핑이 읽는 곳") {
            row("업무", "Dooray API 토큰", dooray)
            row("메신저", "Dooray API 토큰", dooray)
            row("메일", "Dooray 메일 IMAP 계정", ConnectionText.mail(
                hasAccount: mail.hasAccount, enabled: mail.settings.enabled, status: mail.status, checking: mail.checking
            ))
            row("Slack", "AI 계정의 Slack 연결", ConnectionText.slackSummary(
                settings.slack, status: slack.status(runner), checking: slack.checking.contains(runner)
            ))
        }
    }

    private func row(_ name: String, _ via: String, _ badge: ConnectionText.Badge) -> some View {
        HStack(spacing: DS.Space.s10) {
            Text(name).font(DS.Typography.bodyStrong).frame(width: 56, alignment: .leading)
            Text(via).font(DS.Typography.caption).foregroundStyle(DS.Palette.labelSecondary)
            Spacer()
            StatusBadge(badge: badge)
        }
    }
}

/// 연결 탭의 Slack 구획. 포함 여부와 워크스페이스는 바로 저장하고, 상태는 `SlackConnection`에서 읽는다.
struct SlackSection: View {
    let model: AppModel
    let slack: SlackConnection

    @State private var howTo: RunnerName?

    private var settings: BriefingSettings { model.briefing.settings }
    private var runner: RunnerName { settings.realtime.runner }

    var body: some View {
        Section {
            Toggle("Slack을 브리핑에 포함", isOn: Binding(
                get: { settings.slack.enabled },
                set: { on in update { $0.slack.enabled = on } }
            ))
            TextField("워크스페이스", text: Binding(
                get: { settings.slack.workspace },
                set: { name in update { $0.slack.workspace = name } }
            ), prompt: Text("비워 두면 AI 계정에 연결된 워크스페이스"))
            ForEach(RunnerName.allCases, id: \.self) { name in
                runnerRow(name)
            }
            Toggle(isOn: Binding(get: { settings.slack.allowCodex }, set: { on in update { $0.slack.allowCodex = on } })) {
                Text("Codex로 실행할 때도 Slack 읽기")
                Text(ConnectionText.codexWriteWarning)
            }
            .disabled(!settings.slack.enabled)
            HStack {
                Text(ConnectionText.probeNote).font(DS.Typography.caption).foregroundStyle(DS.Palette.labelSecondary)
                Spacer()
                Button("지금 확인") { slack.check(runner, settings: settings) }
                    .disabled(slack.checking.contains(runner))
            }
        } header: {
            Text("Slack")
        } footer: {
            VStack(alignment: .leading, spacing: DS.Space.s4) {
                Text(ConnectionText.tokenNote)
                Text(ConnectionText.disconnectNote)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func runnerRow(_ name: RunnerName) -> some View {
        let status = slack.status(name)
        let checking = slack.checking.contains(name)
        return HStack(spacing: DS.Space.s10) {
            Text("\(BriefingText.runnerName(name)) 계정").frame(width: 104, alignment: .leading)
            StatusBadge(badge: ConnectionText.slack(status, checking: checking))
            if checking {
                ProgressView().controlSize(.small)
            }
            Text(ConnectionText.slackDetail(status, inUse: name == runner))
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Palette.labelSecondary)
                .lineLimit(2)
            Spacer()
            if needsHelp(status) {
                Button("연결 방법") { howTo = name }
                    .popover(isPresented: Binding(get: { howTo == name }, set: { if !$0 { howTo = nil } })) {
                        Text(ConnectionText.howToConnect(name))
                            .font(DS.Typography.caption)
                            .frame(width: 280, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(DS.Space.s12)
                    }
            }
        }
    }

    private func needsHelp(_ status: SlackStatus?) -> Bool {
        switch status {
        case .needsAuth, .unsupported: true
        case .connected, .failed, nil: false
        }
    }

    private func update(_ change: (inout BriefingSettings) -> Void) {
        var briefing = model.briefing
        change(&briefing.settings)
        model.setBriefing(briefing)
    }
}

/// 상태 글자를 둥근 테두리 안에 그린다 (디자인시스템 StatusBadge). 끝난 상태는 기본 글자색 실선,
/// 아직 할 일이 남은 상태는 글자와 테두리 모두 보조 글자색 점선이다.
struct StatusBadge: View {
    let badge: ConnectionText.Badge

    private var color: Color {
        badge.settled ? DS.Palette.labelPrimary : DS.Palette.labelSecondary
    }

    var body: some View {
        Text(badge.label)
            .font(DS.Typography.small)
            .foregroundStyle(color)
            .padding(.horizontal, DS.Space.s8)
            .padding(.vertical, DS.Space.s2)
            .overlay(
                Capsule().strokeBorder(
                    color,
                    style: StrokeStyle(lineWidth: DS.Stroke.thin, dash: badge.settled ? [] : DS.Dash.chip)
                )
            )
    }
}
