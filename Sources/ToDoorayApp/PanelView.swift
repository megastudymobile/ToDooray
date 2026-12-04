import AppKit
import DooraySync
import SwiftUI

/// Lays out `PanelModel.make(state, now)`. Every string, count and partition comes from the model.
struct PanelView: View {
    let model: AppModel
    let perform: (PanelAction) -> Void

    static let width: CGFloat = 344
    /// Transparent room around the glass for its own shadow. A window edge that touches the
    /// glass clips that shadow to a square, which shows as lines past the rounded corners.
    static let shadowMargin: CGFloat = 24

    var body: some View {
        let content = PanelModel.make(state: model.state, filter: model.filter, now: model.now, calendar: .current)
        VStack(spacing: DS.Space.s10) {
            HeaderCard(header: content.header)
            BodyCard(content: content.body, footer: content.footer, filterNote: content.filterNote, perform: perform)
            BriefingLine(model: model, perform: perform)
            BottomBar(isSyncing: model.isSyncing, canRefresh: model.canRefresh, update: model.update.release, perform: perform)
        }
        .padding(DS.Space.s12)
        .frame(width: Self.width)
        .modifier(GlassBackground(cornerRadius: DS.Radius.panel))
        .padding(Self.shadowMargin)
    }
}

/// Liquid Glass on macOS 26 and later, a behind-window material before that. Both draw
/// their own shadow because the panel window has none.
private struct GlassBackground: ViewModifier {
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
        } else {
            content.background(
                MaterialBackground()
                    .clipShape(.rect(cornerRadius: cornerRadius))
                    .shadow(color: DS.Palette.panelShadow, radius: 12, y: 4)
            )
        }
    }
}

private struct MaterialBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

private struct Card: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(DS.Space.s14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DS.Palette.panelCard, in: .rect(cornerRadius: DS.Radius.panelCard))
    }
}

private struct HeaderCard: View {
    let header: PanelModel.Header

    var body: some View {
        HStack(spacing: DS.Space.s12) {
            AppIconTile()
            VStack(alignment: .leading, spacing: DS.Space.s2) {
                Text(header.weekday).font(DS.Typography.title)
                Text(header.date).font(DS.Typography.body).foregroundStyle(DS.Palette.labelSecondary)
            }
            Spacer()
            if let openCount = header.openCount {
                VStack(alignment: .trailing, spacing: 0) {
                    Text("\(openCount)").font(DS.Typography.count)
                    Text(Copy.openCountCaption).font(DS.Typography.small).foregroundStyle(DS.Palette.labelSecondary)
                }
            }
        }
        .modifier(Card())
    }
}

/// 디자인시스템 AppIcon: 40pt 타일에 앱 아이콘 그림.
private struct AppIconTile: View {
    private static let size: CGFloat = 40

    /// 앱 아이콘 그림. `App/Shell/AppIcon.icon`의 Art.png를 128px로 줄여 패키지 리소스에 넣었다.
    /// 시스템이 그리는 앱 아이콘(`NSApp.applicationIconImage`)은 둘레에 여백이 있어 타일을 채우지 못한다.
    @MainActor private static let art = Bundle.module
        .url(forResource: "AppIconArt", withExtension: "png")
        .flatMap { NSImage(contentsOf: $0) }

    var body: some View {
        Image(nsImage: Self.art ?? NSApp.applicationIconImage)
            .resizable()
            .interpolation(.high)
            .frame(width: Self.size, height: Self.size)
            .clipShape(.rect(cornerRadius: DS.Radius.icon))
            .accessibilityHidden(true)
    }
}

private struct BodyCard: View {
    let content: PanelModel.Body
    let footer: String?
    let filterNote: String?
    let perform: (PanelAction) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s12) {
            switch content {
            case .tasks(let today, let next):
                Text(Copy.todaySection).font(DS.Typography.captionStrong).foregroundStyle(DS.Palette.labelSecondary)
                if today.isEmpty {
                    Text(Copy.nothingToday).font(DS.Typography.body).foregroundStyle(DS.Palette.labelSecondary)
                } else {
                    TaskList(rows: today, perform: perform)
                }
                if let next {
                    Divider()
                    NextLine(next: next) { perform(.openTask(next.task)) }
                }
            case .allDone:
                Notice(symbol: "checkmark.circle", message: Copy.allDone)
            case .loading:
                HStack(spacing: DS.Space.s8) {
                    ProgressView().controlSize(.small)
                    Text(Copy.loading).font(DS.Typography.body).foregroundStyle(DS.Palette.labelSecondary)
                }
            case .failed(let message):
                Notice(symbol: "exclamationmark.triangle", message: message)
            case .needsSetup:
                SetupNotice(message: Copy.needsSetup, perform: perform)
            case .authFailed:
                SetupNotice(message: Copy.authFailed, perform: perform)
            }
            if footer != nil || filterNote != nil {
                VStack(alignment: .leading, spacing: DS.Space.s2) {
                    if let footer {
                        Text(footer).foregroundStyle(DS.Palette.labelTertiary)
                    }
                    if let filterNote {
                        Text(filterNote).foregroundStyle(DS.Palette.labelSecondary)
                    }
                }
                .font(DS.Typography.small)
            }
        }
        .modifier(Card())
    }
}

private struct TaskList: View {
    let rows: [PanelModel.Row]
    let perform: (PanelAction) -> Void

    private static let maxVisibleRows = 8
    /// A one-line subject, its detail line and the row's insets.
    private static let rowHeight: CGFloat = 42
    private static let rowSpacing = DS.Space.s4

    var body: some View {
        if rows.count > Self.maxVisibleRows {
            let visible = CGFloat(Self.maxVisibleRows)
            ScrollView {
                stack
            }
            .frame(height: visible * Self.rowHeight + (visible - 1) * Self.rowSpacing)
            .padding(.horizontal, -TaskRow.horizontalInset)
        } else {
            stack
                .padding(.horizontal, -TaskRow.horizontalInset)
                .padding(.vertical, -TaskRow.verticalInset)
        }
    }

    private var stack: some View {
        VStack(alignment: .leading, spacing: Self.rowSpacing) {
            ForEach(rows) { row in
                TaskRow(row: row) { perform(.openTask(row.task)) }
            }
        }
    }
}

private struct TaskRow: View {
    let row: PanelModel.Row
    let open: () -> Void

    /// Room for the hover highlight around the row. The list takes it back at its edges.
    static let horizontalInset = DS.Space.s6
    static let verticalInset = DS.Space.s4

    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: DS.Space.s10) {
                RoundedRectangle(cornerRadius: DS.Radius.bar).fill(row.urgency.color).frame(width: 3.5)
                VStack(alignment: .leading, spacing: DS.Space.s2) {
                    Text(row.subject)
                        .font(DS.Typography.headline)
                        .lineLimit(2)
                    Text(row.detail)
                        .font(DS.Typography.caption)
                        .foregroundStyle(row.urgency == .overdue ? DS.Palette.danger : DS.Palette.labelSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, Self.verticalInset)
            .padding(.horizontal, Self.horizontalInset)
            .background(hovering ? DS.Palette.hoverFill : .clear, in: .rect(cornerRadius: DS.Radius.row))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct NextLine: View {
    let next: PanelModel.Next
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: DS.Space.s6) {
                Text(Copy.nextLabel).foregroundStyle(DS.Palette.labelSecondary)
                Text(next.subject).fontWeight(.semibold).lineLimit(1)
                Spacer(minLength: DS.Space.s4)
                Text(next.when).foregroundStyle(DS.Palette.labelSecondary).fixedSize()
                if next.moreCount > 0 {
                    Text(Copy.more(next.moreCount)).foregroundStyle(DS.Palette.labelTertiary).fixedSize()
                }
            }
            .font(DS.Typography.callout)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

private struct Notice: View {
    let symbol: String
    let message: String

    var body: some View {
        HStack(spacing: DS.Space.s8) {
            Image(systemName: symbol).foregroundStyle(DS.Palette.labelSecondary)
            Text(message).font(DS.Typography.body)
        }
    }
}

private struct SetupNotice: View {
    let message: String
    let perform: (PanelAction) -> Void

    var body: some View {
        // 와이어프레임 01-3의 2·3: 카드 안 간격(12)으로 띄운 작은 버튼.
        VStack(alignment: .leading, spacing: DS.Space.s12) {
            Notice(symbol: "key", message: message)
            Button(Copy.openSettings) { perform(.openSettings) }
                .controlSize(.small)
        }
    }
}

/// 패널의 브리핑 줄. 확인 중에는 경과 시간을 매초 앱 시계로 다시 계산한다. 디버그 실행에서 시계를
/// 멈추면 경과 시간도 멈춘다.
private struct BriefingLine: View {
    let model: AppModel
    let perform: (PanelAction) -> Void

    var body: some View {
        let state = model.briefingState
        let dismissed = model.briefingPromoDismissed
        if let row = BriefingRow.make(state, promoDismissed: dismissed, now: model.now, calendar: .current) {
            if row.ticksEverySecond {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    BriefingRowView(
                        row: BriefingRow.make(state, promoDismissed: dismissed, now: model.currentTime, calendar: .current) ?? row,
                        perform: perform
                    )
                }
            } else {
                BriefingRowView(row: row, perform: perform)
            }
        }
    }
}

private struct BriefingRowView: View {
    let row: BriefingRow
    let perform: (PanelAction) -> Void

    @State private var hovering = false

    var body: some View {
        HStack(spacing: DS.Space.s8) {
            Button { perform(row.action) } label: {
                VStack(alignment: .leading, spacing: DS.Space.s4) {
                    Text(row.title).font(DS.Typography.bodyStrong)
                    if row.showsProgress {
                        ProgressView().progressViewStyle(.linear).controlSize(.small)
                    }
                    if let detail = row.detail {
                        Text(detail)
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Palette.labelSecondary)
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if let button = row.button {
                Button(button.title) { perform(button.action) }
                    .controlSize(.small)
                    .disabled(!button.isEnabled)
            }
            if row.style == .promo {
                Button { perform(.dismissBriefingPromo) } label: {
                    Image(systemName: "xmark")
                        .font(DS.Typography.smallStrong)
                        .foregroundStyle(DS.Palette.labelSecondary)
                }
                .buttonStyle(.plain)
                .help(Copy.briefingDismiss)
                .accessibilityLabel(Copy.briefingDismiss)
            }
        }
        .padding(.horizontal, DS.Space.s14)
        .padding(.vertical, DS.Space.s10)
        .background(
            hovering ? DS.Palette.panelCardHover : DS.Palette.panelCard,
            in: .rect(cornerRadius: DS.Radius.brief)
        )
        .overlay(border)
        .onHover { hovering = $0 }
    }

    /// 와이어프레임 7번: 읽지 않은 브리핑은 강조색 점선, 브리핑이 멈춘 문제는 점선.
    @ViewBuilder private var border: some View {
        let shape = RoundedRectangle(cornerRadius: DS.Radius.brief)
        let dashed = StrokeStyle(lineWidth: DS.Stroke.dash, dash: DS.Dash.row)
        switch row.style {
        case .unread:
            shape.strokeBorder(DS.Palette.accent, style: dashed)
        case .problem:
            shape.strokeBorder(DS.Palette.problemDash, style: dashed)
        case .plain, .promo:
            EmptyView()
        }
    }
}

private struct BottomBar: View {
    let isSyncing: Bool
    let canRefresh: Bool
    let update: Release?
    let perform: (PanelAction) -> Void

    var body: some View {
        HStack(spacing: DS.Space.s14) {
            // 남는 폭은 Spacer 대신 이 단추가 차지한다. Spacer를 두면 그 양옆에 간격(14)이 한 번 더 들어가
            // 업데이트 캡슐이 있을 때 줄이 넘쳐 글이 두 줄로 접힌다(와이어프레임 01-1의 7은 한 줄).
            Button { perform(.openDooray) } label: {
                Label(Copy.openDooray, systemImage: "arrow.up.right.square")
                    .fixedSize()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let update {
                Button { perform(.update) } label: {
                    Text(Copy.update(update.version))
                        .font(DS.Typography.controlSmall)
                        .foregroundStyle(DS.Palette.onAccent)
                        .fixedSize()
                        .padding(.horizontal, DS.Space.s8)
                        .padding(.vertical, DS.Space.s1)
                        .background(DS.Palette.accent, in: .capsule)
                }
                .help(Copy.updateHelp)
            }
            Button { perform(.refresh) } label: {
                if isSyncing {
                    ProgressView().controlSize(.small).frame(width: 16, height: 16)
                } else {
                    Image(systemName: "arrow.clockwise")
                }
            }
            .disabled(isSyncing || !canRefresh)
            .keyboardShortcut("r", modifiers: .command)
            .help(Copy.refresh)
            Button { perform(.openBriefing) } label: {
                Image(systemName: "text.bubble")
            }
            .help(Copy.briefing)
            Button { perform(.openSettings) } label: {
                Image(systemName: "gearshape")
            }
            .help(Copy.settings)
            Button { perform(.quit) } label: {
                Image(systemName: "power")
            }
            .help(Copy.quit)
        }
        .buttonStyle(.plain)
        .font(DS.Typography.body)
        .padding(.horizontal, DS.Space.s10)
        .padding(.vertical, DS.Space.s4)
    }
}

private extension Urgency {
    var color: Color {
        switch self {
        case .overdue: DS.Palette.barOverdue
        case .dueToday: DS.Palette.barToday
        case .upcoming: DS.Palette.barUpcoming
        case .noDue: DS.Palette.barNone
        }
    }
}
