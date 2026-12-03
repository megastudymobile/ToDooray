// Author: JunyoungJung · 2026-12-02
import Briefing
import SwiftUI

/// 피드를 배치한다: 날짜 줄, 대화 화면, 아래 줄. 모든 문구는 `TranscriptModel`에서 온다.
struct TranscriptView: View {
    let feed: BriefingFeed
    let perform: (TranscriptAction) -> Void

    var body: some View {
        VStack(spacing: 0) {
            DateRow(bar: feed.dateBar, filter: feed.options.filter, perform: perform)
            Divider()
            TranscriptList(rows: feed.rows, day: feed.shownDay, focus: feed.focus, perform: perform)
            Divider()
            FooterRow(footer: feed.footer, perform: perform)
        }
        .frame(minWidth: BriefingWindowController.minimumSize.width, minHeight: BriefingWindowController.minimumSize.height)
        .background(DS.Palette.windowBg)
    }
}

private struct DateRow: View {
    let bar: DateBar
    let filter: TranscriptFilter
    let perform: (TranscriptAction) -> Void

    var body: some View {
        HStack(spacing: DS.Space.s8) {
            // 날짜 화살표는 작은 단추다(디자인시스템 DateRow). 톱니 단추는 보통 크기로 둔다.
            Button { bar.previous.map { perform(.showDay($0)) } } label: {
                Image(systemName: "chevron.left").frame(width: 14)
            }
            .controlSize(.small)
            .disabled(bar.previous == nil)
            .help(BriefingCopy.previousDay)
            .accessibilityLabel(BriefingCopy.previousDay)

            Text(bar.title)
                .font(DS.Typography.bodyStrong)
                .monospacedDigit()

            Button { bar.next.map { perform(.showDay($0)) } } label: {
                Image(systemName: "chevron.right").frame(width: 14)
            }
            .controlSize(.small)
            .disabled(bar.next == nil)
            .help(BriefingCopy.nextDay)
            .accessibilityLabel(BriefingCopy.nextDay)

            Spacer(minLength: DS.Space.s8)

            Picker("", selection: Binding(get: { filter }, set: { perform(.setFilter($0)) })) {
                Text(BriefingCopy.filterAll).tag(TranscriptFilter.all)
                Text(BriefingCopy.filterOpenOnly).tag(TranscriptFilter.openOnly)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            Button { perform(.openSettings) } label: {
                Image(systemName: "gearshape")
            }
            .help(BriefingCopy.settings)
            .accessibilityLabel(BriefingCopy.settings)
        }
        .controlSize(.regular)
        .padding(.horizontal, DS.Space.s12)
        .padding(.vertical, DS.Space.s8)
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
                    ForEach(rows) { row in
                        RowView(row: row, perform: perform)
                    }
                }
                .padding(DS.Space.s14)
            }
            // 채팅처럼 최신 브리핑이 맨 아래에 있으므로, 창을 열거나 날짜를 바꾸면 맨 아래로 간다.
            // 알림을 눌러 열었으면 그 브리핑을 위에 맞춘다. 내용이 짧으면 위에서부터 채운다.
            .onAppear { scroll(proxy) }
            .onChange(of: day) { scroll(proxy) }
            .onChange(of: focus) { scroll(proxy) }
        }
    }
}

private extension TranscriptList {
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
            RealtimeBubbleView(bubble: bubble, perform: perform)
        case .full(let bubble):
            FullBubbleView(bubble: bubble, perform: perform)
        case .action(let bubble):
            ActionBubbleView(bubble: bubble)
        case .question(let bubble):
            QuestionBubbleView(bubble: bubble, perform: perform)
        case .ruleSuggestion(let bubble):
            RuleSuggestionBubbleView(bubble: bubble, perform: perform)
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
            // 디자인시스템의 `divider` 색은 토큰에 없어 시스템 구분선 색을 쓴다.
            .overlay(Capsule().strokeBorder(.separator, lineWidth: 1))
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
                Text(title).font(DS.Typography.bodyStrong)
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
            .overlay(RoundedRectangle(cornerRadius: DS.Radius.card).strokeBorder(DS.Palette.bubbleBorder, lineWidth: 1))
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

private struct FooterRow: View {
    let footer: TranscriptFooter
    let perform: (TranscriptAction) -> Void

    var body: some View {
        HStack(spacing: DS.Space.s10) {
            VStack(alignment: .leading, spacing: DS.Space.s2) {
                Text(footer.title).font(DS.Typography.captionStrong)
                if let detail = footer.detail {
                    Text(detail).font(DS.Typography.caption).foregroundStyle(DS.Palette.labelSecondary)
                }
            }
            Spacer(minLength: DS.Space.s8)
            Button(BriefingCopy.briefNow) { perform(.briefNow) }
                .buttonStyle(.borderedProminent)
                .disabled(!footer.canBriefNow)
        }
        .padding(.horizontal, DS.Space.s12)
        .padding(.vertical, DS.Space.s10)
        .background(DS.Palette.bubbleBg)
    }
}
