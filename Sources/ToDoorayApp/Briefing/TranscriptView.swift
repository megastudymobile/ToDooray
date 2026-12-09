// Author: JunyoungJung · 2026-12-02
import Briefing
import SwiftUI

/// 패널의 브리핑 탭. 날짜 줄, 대화 목록, 아래 줄을 여백 없는 카드 하나에 담는다. 줄 높이는 업무 탭
/// 카드와 같다(`PanelCardMetrics`). 모든 문구는 `TranscriptModel`에서 온다.
struct BriefingTabView: View {
    let feed: BriefingFeed
    let perform: (TranscriptAction) -> Void

    var body: some View {
        VStack(spacing: 0) {
            DateRow(bar: feed.dateBar, filter: feed.options.filter, perform: perform)
                .frame(height: PanelCardMetrics.barHeight)
            Divider()
            TranscriptList(rows: feed.rows, day: feed.shownDay, focus: feed.focus, perform: perform)
                .frame(maxHeight: .infinity)
            Divider()
            FooterRow(feed: feed, perform: perform)
                .frame(height: PanelCardMetrics.footerHeight)
        }
        .background(DS.Palette.panelCard)
        .clipShape(.rect(cornerRadius: DS.Radius.panelCard))
    }
}

private struct DateRow: View {
    let bar: DateBar
    let filter: TranscriptFilter
    let perform: (TranscriptAction) -> Void

    var body: some View {
        HStack(spacing: DS.Space.s8) {
            // 날짜 화살표는 작은 단추다(디자인시스템 DateRow).
            Button { bar.previous.map { perform(.showDay($0)) } } label: {
                Image(systemName: "chevron.left").frame(width: 14)
            }
            .controlSize(.small)
            .disabled(bar.previous == nil)
            .help(BriefingCopy.previousDay)
            .accessibilityLabel(BriefingCopy.previousDay)

            // 패널 카드 폭(376)에서도 날짜가 잘리지 않게 한다.
            Text(bar.title)
                .font(DS.Typography.headline)
                .monospacedDigit()
                .fixedSize()

            Button { bar.next.map { perform(.showDay($0)) } } label: {
                Image(systemName: "chevron.right").frame(width: 14)
            }
            .controlSize(.small)
            .disabled(bar.next == nil)
            .help(BriefingCopy.nextDay)
            .accessibilityLabel(BriefingCopy.nextDay)

            Spacer(minLength: DS.Space.s8)

            // 설정 단추는 패널 아래 줄에 있으므로 톱니를 두지 않는다.
            Picker("", selection: Binding(get: { filter }, set: { perform(.setFilter($0)) })) {
                Text(BriefingCopy.filterAll).tag(TranscriptFilter.all)
                Text(BriefingCopy.filterOpenOnly).tag(TranscriptFilter.openOnly)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()
        }
        .controlSize(.regular)
        .padding(.horizontal, DS.Space.s12)
    }
}

private struct TranscriptList: View {
    let rows: [TranscriptRow]
    let day: LocalDay
    let focus: BriefingFocus?
    let perform: (TranscriptAction) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: DS.Space.s10) {
                    let newRowIDs = Self.rowIDsAfterNewMarker(rows)
                    ForEach(rows) { row in
                        RowView(row: row, isNew: newRowIDs.contains(row.id), perform: perform)
                    }
                }
                .padding(DS.Space.s14)
                // 내용이 목록보다 짧으면 채팅처럼 아래에 붙인다.
                .frame(maxWidth: .infinity, minHeight: PanelCardMetrics.listHeight, alignment: .bottom)
            }
            // 채팅처럼 최신 브리핑이 맨 아래에 있으므로, 처음 그릴 때와 날짜를 바꿀 때 맨 아래로 간다.
            // 탭을 오갈 때는 이 목록이 사라지지 않으므로 보던 위치를 그대로 둔다.
            // 알림을 눌러 열었으면 그 브리핑을 위에 맞춘다.
            .onAppear { scroll(proxy) }
            .onChange(of: day) { scroll(proxy) }
            .onChange(of: focus) { scroll(proxy) }
            // "만드는 중" 메시지가 생기면 맨 아래의 그 메시지를 보여 준다.
            .onChange(of: rows.last?.id == TranscriptRow.progressRowID) { _, isMaking in
                if isMaking { proxy.scrollTo(TranscriptRow.progressRowID, anchor: .bottom) }
            }
        }
    }
}

private extension TranscriptList {
    /// '여기부터 새 브리핑' 뒤에 오는 행. 이 행들의 브리핑 묶음은 세로선을 강조색으로 긋는다.
    static func rowIDsAfterNewMarker(_ rows: [TranscriptRow]) -> Set<TranscriptRow.ID> {
        guard let marker = rows.firstIndex(where: { if case .newMarker = $0 { true } else { false } }) else { return [] }
        return Set(rows[(marker + 1)...].map(\.id))
    }

    func scroll(_ proxy: ScrollViewProxy) {
        // "미처리만"으로 숨겨진 브리핑이면 맨 아래로 간다.
        if let focus, rows.contains(where: { $0.id == focus.rowID }) {
            proxy.scrollTo(focus.rowID, anchor: .top)
            return
        }
        guard let last = rows.last?.id else { return }
        proxy.scrollTo(last, anchor: .bottom)
    }
}

private struct RowView: View {
    let row: TranscriptRow
    /// '여기부터 새 브리핑' 뒤의 행이다.
    let isNew: Bool
    let perform: (TranscriptAction) -> Void

    var body: some View {
        switch row {
        case .dayHeader(let text):
            DayHeader(text: text)
        case .previousDay(let previous):
            FoldedLine(title: previous.title, summary: previous.summary, symbol: "chevron.left") {
                perform(.showDay(previous.day))
            }
        case .carriedOver(let group):
            CarriedOverView(group: group, perform: perform)
        case .collapsedFull(let full):
            FoldedLine(title: full.title, summary: full.summary, symbol: "chevron.right") {
                perform(.toggleFull(full.id))
            }
        case .realtime(let bubble):
            RealtimeBubbleView(bubble: bubble, emphasized: isNew, perform: perform)
        case .full(let bubble):
            FullBubbleView(bubble: bubble, emphasized: isNew, perform: perform)
        case .action(let bubble):
            ActionBubbleView(bubble: bubble)
        case .question(let bubble):
            QuestionBubbleView(bubble: bubble, emphasized: isNew, perform: perform)
        case .ruleSuggestion(let bubble):
            RuleSuggestionBubbleView(bubble: bubble, emphasized: isNew, perform: perform)
        case .progress(let bubble):
            ProgressBubbleView(bubble: bubble)
        case .newMarker:
            NoteDivider(text: BriefingCopy.newFromHere, emphasized: true)
        case .quietRun(let text), .workEnded(let text):
            NoteDivider(text: text, emphasized: false)
        case .empty(let state):
            EmptyStateView(state: state, perform: perform)
        }
    }
}

private struct DayHeader: View {
    let text: String

    var body: some View {
        Text(text)
            .font(DS.Typography.caption)
            .foregroundStyle(DS.Palette.labelSecondary)
            .padding(.horizontal, DS.Space.s10)
            .padding(.vertical, DS.Space.s2)
            .overlay(Capsule().strokeBorder(DS.Palette.divider, lineWidth: DS.Stroke.thin))
            .frame(maxWidth: .infinity)
    }
}

/// 더 많은 내용을 대신하는 한 줄: 전날, 또는 접힌 전체 브리핑.
private struct FoldedLine: View {
    let title: String
    let summary: String
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: DS.Space.s8) {
                Image(systemName: symbol)
                    .font(DS.Typography.smallStrong)
                    .foregroundStyle(DS.Palette.labelSecondary)
                Text(title).font(DS.Typography.headline)
                Spacer(minLength: DS.Space.s8)
                // 요약은 줄을 바꾸지 않는다. 좁으면 제목이 줄을 바꾼다.
                Text(summary)
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.labelSecondary)
                    .fixedSize()
            }
            .padding(.horizontal, DS.Space.s12)
            .padding(.vertical, DS.Space.s8)
            .background(DS.Palette.bubbleBg, in: .rect(cornerRadius: DS.Radius.card))
            .overlay(RoundedRectangle(cornerRadius: DS.Radius.card).strokeBorder(DS.Palette.bubbleBorder, lineWidth: DS.Stroke.thin))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// 가운데에 짧은 메모가 있는 얇은 가로선.
private struct NoteDivider: View {
    let text: String
    let emphasized: Bool

    var body: some View {
        HStack(spacing: DS.Space.s8) {
            line
            Text(text)
                .font(emphasized ? DS.Typography.captionStrong : DS.Typography.caption)
                .foregroundStyle(emphasized ? DS.Palette.accent : DS.Palette.labelSecondary)
                .fixedSize()
            line
        }
        .padding(.vertical, DS.Space.s2)
    }

    private var line: some View {
        Rectangle()
            .fill(emphasized ? DS.Palette.noteLineAccent : DS.Palette.noteLine)
            .frame(height: 1)
    }
}

/// 아래 줄. 확인하는 중에는 경과 시간을 매초 앱 시계로 다시 계산한다.
private struct FooterRow: View {
    let feed: BriefingFeed
    let perform: (TranscriptAction) -> Void

    var body: some View {
        let footer = feed.footer
        if footer.ticksEverySecond {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                FooterContent(footer: feed.tickingFooter, perform: perform)
            }
        } else {
            FooterContent(footer: footer, perform: perform)
        }
    }
}

private struct FooterContent: View {
    let footer: TranscriptFooter
    let perform: (TranscriptAction) -> Void

    var body: some View {
        HStack(spacing: DS.Space.s10) {
            VStack(alignment: .leading, spacing: DS.Space.s2) {
                Text(footer.title)
                    .font(DS.Typography.bodyStrong)
                    .foregroundStyle(footer.isProblem ? DS.Palette.danger : DS.Palette.labelPrimary)
                if let detail = footer.detail {
                    Text(detail)
                        .font(DS.Typography.body)
                        .foregroundStyle(DS.Palette.labelSecondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
            }
            Spacer(minLength: DS.Space.s8)
            button
        }
        .padding(.horizontal, DS.Space.s12)
        .frame(maxHeight: .infinity)
        .background(DS.Palette.bubbleBg)
    }

    /// 실행하지 못함의 "설정 열기"는 회색, 나머지는 강조색 단추다(디자인시스템 TranscriptFooter).
    @ViewBuilder private var button: some View {
        switch footer.button {
        case .briefNow(let enabled):
            Button(BriefingCopy.briefNow) { perform(.briefNow) }
                .buttonStyle(.borderedProminent)
                .disabled(!enabled)
        case .checkNow:
            Button(Copy.briefingCheckNow) { perform(.checkNow) }
                .buttonStyle(.borderedProminent)
        case .openSettings:
            Button(Copy.openSettings) { perform(.openSettings) }
        }
    }
}
