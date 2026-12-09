import AppKit
import DooraySync
import SwiftUI

/// Lays out `PanelModel.make(state, now)`. Every string, count and partition comes from the model.
/// 머리 카드의 남은 업무·미확인 브리핑 수가 업무·브리핑 탭이다. 브리핑 탭은 `BriefingTabView`가 그린다.
struct PanelView: View {
    let model: AppModel
    let tabs: PanelTabSelection
    let briefing: BriefingTab
    let perform: (PanelAction) -> Void

    static let width: CGFloat = 400
    /// Transparent room around the glass for its own shadow. A window edge that touches the
    /// glass clips that shadow to a square, which shows as lines past the rounded corners.
    static let shadowMargin: CGFloat = 24

    var body: some View {
        let content = PanelModel.make(
            state: model.state,
            filter: model.filter,
            display: model.display,
            unreadBriefings: model.unreadBriefingCount,
            now: model.now,
            calendar: .current
        )
        let menu = RowMenu(now: model.now, locked: model.taskEdit?.isSending == true)
        let briefingEnabled = model.briefing.enabled
        let tab = tabs.shown(briefingEnabled: briefingEnabled)
        VStack(spacing: DS.Space.s10) {
            HeaderCard(header: content.header, tab: tab, perform: perform)
            // 두 탭을 함께 그려 두고 고른 탭만 보인다. 숨긴 탭도 살아 있어 탭마다 스크롤 위치가 남고,
            // 가운데 칸 높이가 같아 탭을 바꿔도 패널 크기와 줄 위치가 움직이지 않는다.
            ZStack(alignment: .top) {
                VStack(spacing: DS.Space.s10) {
                    TasksCard(
                        content: content.body,
                        footer: content.footer,
                        filterNote: content.filterNote,
                        userHiddenNote: content.userHiddenNote,
                        menu: menu,
                        sort: model.display.sort,
                        perform: perform
                    )
                    // 고치기 카드가 뜨면 업무 카드의 스크롤 칸이 그만큼 줄어 전체 높이는 그대로다.
                    if let edit = model.taskEdit {
                        EditCard(edit: edit, now: model.now, perform: perform)
                    }
                }
                .shownAsTab(tab == .tasks)
                if briefingEnabled {
                    BriefingTabView(feed: briefing.feed, perform: briefing.perform)
                        .shownAsTab(tab == .briefing)
                }
            }
            .frame(height: PanelCardMetrics.cardHeight)
            BottomBar(
                isSyncing: model.isSyncing,
                canRefresh: model.canRefresh,
                update: model.update.release,
                showsBriefing: briefingEnabled,
                perform: perform
            )
        }
        .padding(DS.Space.s12)
        .frame(width: Self.width)
        .modifier(GlassBackground(cornerRadius: DS.Radius.panel))
        .padding(Self.shadowMargin)
        // 탭을 바꾸면 내용 높이가 먼저 바뀌고 창 높이는 다음 차례에 따라온다. 그 사이 내용이 창 가운데에
        // 그려지면 패널 전체가 위아래로 흔들리므로, 위쪽에 붙여 머리 카드가 움직이지 않게 한다.
        .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
    }
}

/// 두 탭 가운데 카드의 공통 치수(디자인시스템 TaskCard·PanelCard). 업무 탭의 위 줄·아래 줄은 브리핑
/// 탭의 날짜 줄·아래 줄과 높이가 같고, 두 카드의 전체 높이도 같다.
enum PanelCardMetrics {
    /// 업무 탭의 '오늘' 줄, 브리핑 탭의 날짜 줄.
    static let barHeight: CGFloat = 36
    /// 업무 목록·대화 목록 칸. 넘치면 이 칸이 스크롤한다(와이어프레임 01-5).
    static let listHeight: CGFloat = 600
    /// 업무 탭의 갱신 표시 줄, 브리핑 탭의 아래 줄.
    static let footerHeight: CGFloat = 54
    /// 구분선 두 줄을 더한 카드 높이.
    static let cardHeight = barHeight + 1 + listHeight + 1 + footerHeight
}

private extension View {
    /// 패널 탭 하나. 고르지 않은 탭은 보이지 않고 누를 수 없으며, 입력 초점도 받지 않는다.
    func shownAsTab(_ isShown: Bool) -> some View {
        opacity(isShown ? 1 : 0)
            .allowsHitTesting(isShown)
            .accessibilityHidden(!isShown)
            .disabled(!isShown)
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
    /// 지금 보이는 탭. 숫자가 탭이 아니면(브리핑 꺼짐) 쓰지 않는다.
    let tab: PanelTab
    let perform: (PanelAction) -> Void

    var body: some View {
        HStack(spacing: DS.Space.s12) {
            AppIconTile()
            VStack(alignment: .leading, spacing: DS.Space.s2) {
                Text(header.weekday).font(DS.Typography.title)
                Text(header.date).font(DS.Typography.body).foregroundStyle(DS.Palette.labelSecondary)
            }
            .fixedSize()
            // 숫자가 둘이면 폭(292)이 빠듯하므로 Spacer의 최소 간격을 두지 않는다. 양옆 간격(12)은 그대로 남는다.
            Spacer(minLength: 0)
            if header.isTabs {
                tabs
            } else if let openCount = header.openCountText {
                HeaderCount(text: openCount, caption: Copy.openCountCaption, emphasized: false, tabState: nil)
            }
        }
        .modifier(Card())
    }

    /// 남은 업무를 누르면 업무 탭, 미확인 브리핑을 누르면 브리핑 탭이다. 고른 쪽 설명 아래에 밑줄을 긋는다.
    private var tabs: some View {
        let unread = header.unreadBriefings ?? 0
        return HStack(alignment: .top, spacing: DS.Space.s14) {
            HeaderTab(selected: tab == .tasks, help: Copy.openCountHelp, action: { perform(.showTasks) }) {
                HeaderCount(
                    text: header.openCountText ?? Copy.openCountUnknown,
                    caption: Copy.openCountCaption,
                    emphasized: false,
                    tabState: tab == .tasks ? .selected : .unselected
                )
            }
            HeaderTab(selected: tab == .briefing, help: Copy.unreadBriefingHelp, action: { perform(.openBriefing) }) {
                // 읽지 않은 할 일이 있으면 고르지 않은 탭이어도 숫자를 강조색으로 쓴다.
                HeaderCount(
                    text: "\(unread)",
                    caption: Copy.unreadBriefingCaption,
                    emphasized: unread > 0,
                    tabState: tab == .briefing ? .selected : .unselected
                )
            }
        }
    }
}

/// 숫자가 탭일 때 그 탭을 골랐는지. 숫자가 탭이 아니면(브리핑 꺼짐) nil로 둔다.
private enum HeaderTabState {
    case selected
    case unselected
}

/// 머리 카드의 숫자 탭 하나. 고른 탭은 설명 아래에 2pt 밑줄을 긋는다.
private struct HeaderTab<Label: View>: View {
    /// 설명과 밑줄 사이 간격. 밑줄 자리는 고르지 않은 탭에도 비워 두어 두 숫자의 높이를 맞춘다.
    private static var underlineGap: CGFloat { DS.Space.s6 }
    private static var underlineHeight: CGFloat { 2 }
    /// 밑줄은 설명 글자와 같은 진한 색이다. 패널 유리 배경 위에서 도형을 `Color.primary`로 채우면
    /// 글자보다 흐리게 그려지므로(화면 캡처 실측: 글자 0, 도형 171) 불투명한 `textColor`를 쓴다.
    private static var underlineColor: Color { Color(nsColor: .textColor) }

    let selected: Bool
    let help: String
    let action: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        Button(action: action) {
            label
                .padding(.bottom, Self.underlineGap)
                .overlay(alignment: .bottom) {
                    if selected {
                        Capsule()
                            .fill(Self.underlineColor)
                            .frame(height: Self.underlineHeight)
                    }
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}

/// 머리 카드 오른쪽의 큰 숫자와 그 아래 설명.
/// 고른 탭은 설명을 굵고 진하게, 고르지 않은 탭은 숫자와 설명을 흐리게 쓴다. 강조색 숫자는 그대로 둔다.
private struct HeaderCount: View {
    let text: String
    let caption: String
    let emphasized: Bool
    let tabState: HeaderTabState?

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text(text)
                .font(DS.Typography.count)
                .foregroundStyle(numberStyle)
            // "미확인 브리핑"이 두 줄로 접히지 않게 한다. 날짜 쪽이 남는 폭을 쓴다.
            Text(caption)
                .font(DS.Typography.small)
                .fontWeight(tabState == .selected ? .semibold : nil)
                .foregroundStyle(captionStyle)
                .fixedSize()
        }
        .accessibilityElement(children: .combine)
    }

    private var numberStyle: AnyShapeStyle {
        if emphasized { return AnyShapeStyle(DS.Palette.accent) }
        if tabState == .unselected { return AnyShapeStyle(DS.Palette.labelTertiary) }
        return AnyShapeStyle(DS.Palette.labelPrimary)
    }

    private var captionStyle: AnyShapeStyle {
        switch tabState {
        case .selected: AnyShapeStyle(DS.Palette.labelPrimary)
        case .unselected: AnyShapeStyle(DS.Palette.labelTertiary)
        case nil: AnyShapeStyle(DS.Palette.labelSecondary)
        }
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

/// 업무 탭 카드(디자인시스템 TaskCard): '오늘' 줄 → 스크롤 칸 → 갱신 표시 줄. 브리핑 탭 카드와 높이·구조가 같다.
private struct TasksCard: View {
    let content: PanelModel.Body
    let footer: String?
    let filterNote: String?
    let userHiddenNote: String?
    let menu: RowMenu
    let sort: TaskSort
    let perform: (PanelAction) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: DS.Space.s8) {
                Text(Copy.todaySection).font(DS.Typography.captionStrong).foregroundStyle(DS.Palette.labelSecondary)
                Spacer(minLength: 0)
                // 정렬은 업무 목록이 있을 때만 둔다.
                if case .tasks = content {
                    SortMenu(sort: sort, perform: perform)
                }
            }
            .padding(.horizontal, DS.Space.s14)
            .frame(height: PanelCardMetrics.barHeight)
            Divider()
            ScrollView {
                TasksContent(content: content, menu: menu, perform: perform)
                    .padding(DS.Space.s14)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: .infinity)
            Divider()
            TasksFooter(footer: footer, filterNote: filterNote, userHiddenNote: userHiddenNote, perform: perform)
                .frame(height: PanelCardMetrics.footerHeight)
        }
        .background(DS.Palette.panelCard)
        .clipShape(.rect(cornerRadius: DS.Radius.panelCard))
    }
}

/// 업무 카드 스크롤 칸의 내용: 오늘 목록, 밀린 업무 묶음, 다음 줄, 또는 상태 안내.
private struct TasksContent: View {
    let content: PanelModel.Body
    let menu: RowMenu
    let perform: (PanelAction) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s12) {
            switch content {
            case .tasks(let today, let stale, let next):
                if today.isEmpty {
                    Text(Copy.nothingToday).font(DS.Typography.body).foregroundStyle(DS.Palette.labelSecondary)
                } else {
                    TaskList(rows: today, menu: menu, perform: perform)
                }
                if let stale {
                    StaleSection(group: stale, menu: menu, perform: perform)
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
        }
    }
}

/// 업무 카드 아래 줄. 첫 줄은 갱신 표시, 둘째 줄은 필터·직접 숨긴 업무 안내다. 쓸 글이 없어도 줄은 남긴다.
private struct TasksFooter: View {
    let footer: String?
    let filterNote: String?
    let userHiddenNote: String?
    let perform: (PanelAction) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s2) {
            if let footer {
                Text(footer).foregroundStyle(DS.Palette.labelTertiary)
            }
            if filterNote != nil || userHiddenNote != nil {
                HStack(spacing: 0) {
                    if let filterNote {
                        Text(filterNote).foregroundStyle(DS.Palette.labelSecondary)
                    }
                    if filterNote != nil, userHiddenNote != nil {
                        Text(" · ").foregroundStyle(DS.Palette.labelSecondary)
                    }
                    if let userHiddenNote {
                        // 숨긴 업무는 설정 창의 목록에서 다시 보이게 할 수 있다.
                        Button { perform(.openHiddenTasks) } label: {
                            Text(userHiddenNote).foregroundStyle(DS.Palette.labelSecondary).underline()
                        }
                        .buttonStyle(.plain)
                        .help(Copy.userHiddenHelp)
                    }
                }
            }
        }
        .font(DS.Typography.small)
        .lineLimit(1)
        .padding(.horizontal, DS.Space.s14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(DS.Palette.bubbleBg)
    }
}

/// 오래 밀린 업무 묶음. 처음에는 접혀 있고, 머리 줄을 누르면 펼친다. 펼친 목록은 업무 카드의 스크롤 칸과 함께 스크롤한다.
private struct StaleSection: View {
    let group: PanelModel.StaleGroup
    let menu: RowMenu
    let perform: (PanelAction) -> Void

    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s8) {
            Button { expanded.toggle() } label: {
                HStack(spacing: DS.Space.s6) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(DS.Typography.smallStrong)
                        .frame(width: 12)
                    Text(group.title).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .font(DS.Typography.callout)
                .foregroundStyle(DS.Palette.labelSecondary)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityValue(expanded ? "펼침" : "접힘")
            if expanded {
                TaskList(rows: group.rows, quiet: true, menu: menu, perform: perform)
            }
        }
    }
}

private struct TaskList: View {
    let rows: [PanelModel.Row]
    /// 오래 밀린 업무처럼 덜 눈에 띄게 그릴 목록.
    var quiet = false
    let menu: RowMenu
    let perform: (PanelAction) -> Void

    /// 목록은 따로 스크롤하지 않는다. 업무 카드의 스크롤 칸 전체가 스크롤한다.
    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s4) {
            ForEach(rows) { row in
                TaskRow(row: row, quiet: quiet, menu: menu, perform: perform)
            }
        }
        .padding(.horizontal, -TaskRow.horizontalInset)
        .padding(.vertical, -TaskRow.verticalInset)
    }
}

/// "오늘" 제목 오른쪽의 정렬 메뉴. 고른 정렬에 체크 표시가 붙는다.
private struct SortMenu: View {
    let sort: TaskSort
    let perform: (PanelAction) -> Void

    var body: some View {
        Menu {
            Picker(Copy.sortMenu, selection: Binding(get: { sort }, set: { perform(.setSort($0)) })) {
                ForEach(TaskSort.allCases, id: \.self) { option in
                    Text(option.title).tag(option)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: DS.Space.s4) {
                Image(systemName: "arrow.up.arrow.down")
                Text(sort.title)
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .font(DS.Typography.captionStrong)
        .foregroundStyle(DS.Palette.labelSecondary)
        .help(Copy.sortMenu)
        .accessibilityLabel("\(Copy.sortMenu): \(sort.title)")
    }
}

/// 업무 줄의 우클릭 메뉴가 쓰는 값.
private struct RowMenu {
    /// 마감 프리셋의 기준 시각.
    let now: Date
    /// 다른 고치기를 보내는 중이면 고치기 메뉴를 막는다.
    let locked: Bool
}

private struct TaskRow: View {
    let row: PanelModel.Row
    let quiet: Bool
    let menu: RowMenu
    let perform: (PanelAction) -> Void

    /// Room for the hover highlight around the row. The list takes it back at its edges.
    static let horizontalInset = DS.Space.s6
    static let verticalInset = DS.Space.s4

    @State private var hovering = false

    var body: some View {
        Button { perform(.openTask(row.task)) } label: {
            HStack(spacing: DS.Space.s10) {
                RoundedRectangle(cornerRadius: DS.Radius.bar).fill(quiet ? DS.Palette.barNone : row.urgency.color).frame(width: 3.5)
                VStack(alignment: .leading, spacing: DS.Space.s2) {
                    Text(row.subject)
                        .font(DS.Typography.headline)
                        .lineLimit(2)
                    Text(row.detail)
                        .font(DS.Typography.caption)
                        .foregroundStyle(row.urgency == .overdue && !quiet ? DS.Palette.danger : DS.Palette.labelSecondary)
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
        .contextMenu {
            let task = row.task
            Menu(Copy.changeDueMenu) {
                ForEach(DuePreset.choices(for: task, now: menu.now, calendar: .current), id: \.preset) { choice in
                    Button(Copy.duePreset(choice.preset, due: choice.due, calendar: .current)) {
                        perform(.changeDue(task, choice.due))
                    }
                }
                Divider()
                Button(Copy.pickDueMenu) { perform(.pickDue(task)) }
                if task.dueDate != nil {
                    Button(Copy.removeDueMenu) { perform(.changeDue(task, nil)) }
                }
            }
            .disabled(menu.locked)
            Button(Copy.completeMenu) { perform(.beginEdit(.confirmingDone(task))) }
                .disabled(menu.locked)
            Divider()
            ForEach(TaskDisplay.HideOption.allCases, id: \.self) { option in
                Button(option.title) { perform(.hide(task, option)) }
            }
        }
    }
}

/// 패널 안의 업무 고치기 카드: 완료 확인, 보내는 중, 결과. 날짜 고르기는 알럿(`DueDateAlert`)으로 띄운다.
private struct EditCard: View {
    let edit: TaskEdit
    let now: Date
    let perform: (PanelAction) -> Void

    var body: some View {
        Group {
            switch edit {
            case .confirmingDone(let task):
                CompleteForm(task: task, perform: perform).id(task.id)
            case .sending(let task, let action):
                HStack(spacing: DS.Space.s8) {
                    ProgressView().controlSize(.small)
                    Text(Copy.editSending(task, action)).font(DS.Typography.body)
                }
            case .finished(let outcome):
                EditResult(symbol: "checkmark.circle", message: Copy.editOutcome(outcome, calendar: .current), perform: perform) {
                    if case .moved = outcome {
                        Button(Copy.editUndo) { perform(.undoDueChange) }.controlSize(.small)
                    }
                }
            case .failed(let task, let failure):
                EditResult(symbol: "exclamationmark.triangle", message: Copy.editFailure(task, failure), perform: perform) {
                    Button(Copy.editOpenInDooray) { perform(.openTask(task)) }.controlSize(.small)
                }
            }
        }
        .modifier(Card())
    }
}

/// 고친 결과 한 줄과 닫기 단추.
private struct EditResult<Actions: View>: View {
    let symbol: String
    let message: String
    let perform: (PanelAction) -> Void
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s10) {
            HStack(alignment: .top, spacing: DS.Space.s8) {
                Image(systemName: symbol).foregroundStyle(DS.Palette.labelSecondary)
                Text(message).font(DS.Typography.body).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button { perform(.dismissEdit) } label: {
                    Image(systemName: "xmark")
                        .font(DS.Typography.smallStrong)
                        .foregroundStyle(DS.Palette.labelSecondary)
                }
                .buttonStyle(.plain)
                .help(Copy.editDismiss)
                .accessibilityLabel(Copy.editDismiss)
            }
            HStack(spacing: DS.Space.s8) {
                actions()
            }
        }
    }
}

/// "완료로 바꾸기…"의 확인과 남길 댓글.
private struct CompleteForm: View {
    let task: DoorayTask
    let perform: (PanelAction) -> Void
    @State private var comment = ""

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s10) {
            EditFormTitle(title: Copy.completeTitle, task: task)
            Text(Copy.completeWarning).font(DS.Typography.callout).foregroundStyle(DS.Palette.labelSecondary)
            TextField(Copy.completeCommentPlaceholder, text: $comment, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...4)
            HStack(spacing: DS.Space.s8) {
                Spacer(minLength: 0)
                Button(Copy.editCancel) { perform(.dismissEdit) }
                Button(Copy.completeConfirm) { perform(.complete(task, comment: comment)) }
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.small)
        }
    }
}

private struct EditFormTitle: View {
    let title: String
    let task: DoorayTask

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s2) {
            Text(title).font(DS.Typography.bodyStrong)
            Text(Copy.editTarget(task))
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Palette.labelSecondary)
                .lineLimit(1)
        }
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

private struct BottomBar: View {
    let isSyncing: Bool
    let canRefresh: Bool
    let update: Release?
    /// 브리핑이 꺼져 있으면 브리핑 탭이 없으므로 브리핑 단추를 뺀다.
    let showsBriefing: Bool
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
            if showsBriefing {
                Button { perform(.openBriefing) } label: {
                    Image(systemName: "text.bubble")
                }
                .help(Copy.briefing)
            }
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
