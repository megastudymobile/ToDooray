// Author: JunyoungJung · 2026-12-02
import Briefing
import SwiftUI

/// 할 일 카드 한 장. 미처리 카드는 모든 내용을 보여 주고, 한 줄 카드는 누르기 전까지 한 줄로 둔다.
/// 처리한 카드는 회색 한 줄로 줄고, 바꿀 수 있는 동안 "되돌리기"를 보여 준다.
struct TodoCardView: View {
    let card: TodoCard
    let perform: (TranscriptAction) -> Void

    @State private var expanded = false

    var body: some View {
        switch card.state {
        case .open:
            if card.isCompact && !expanded {
                compactLine
            } else {
                fullCard
            }
        case .done:
            doneLine
        case .notTodo:
            notTodoLine
        }
    }

    // MARK: 미처리

    private var fullCard: some View {
        HStack(alignment: .top, spacing: DS.Space.s10) {
            DueBar(bar: card.bar)
            VStack(alignment: .leading, spacing: DS.Space.s4) {
                HStack(alignment: .firstTextBaseline, spacing: DS.Space.s6) {
                    ForEach(card.sources, id: \.self) { SourceChip(name: $0) }
                    Text(card.title)
                        .font(DS.Typography.headline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    badge
                }
                if let due = card.due {
                    Text(due)
                        .font(card.isOverdue ? DS.Typography.captionStrong : DS.Typography.caption)
                        .foregroundStyle(card.isOverdue ? DS.Palette.danger : DS.Palette.labelSecondary)
                }
                Text(card.nextAction)
                    .font(DS.Typography.body)
                    .fixedSize(horizontal: false, vertical: true)
                originLine
                if card.isActionable {
                    HStack(spacing: DS.Space.s6) {
                        Button(BriefingCopy.markDone) { perform(.mark(.done(card.ref))) }
                        Button(BriefingCopy.markNotTodo) { perform(.mark(.notTodo(card.ref))) }
                    }
                    .controlSize(.small)
                    .padding(.top, DS.Space.s4)
                }
            }
        }
        .modifier(CardFrame(isOverdue: card.isOverdue))
        .onTapGesture {
            if card.isCompact { expanded = false }
        }
    }

    private var compactLine: some View {
        Button { expanded = true } label: {
            HStack(spacing: DS.Space.s8) {
                DueBar(bar: card.bar).frame(height: DueBar.lineHeight)
                ForEach(card.sources, id: \.self) { SourceChip(name: $0) }
                Text(card.title)
                    .font(DS.Typography.bodyStrong)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let due = card.due {
                    // 기한은 자르지 않고, 좁으면 제목을 줄인다.
                    Text(due)
                        .font(DS.Typography.caption)
                        .foregroundStyle(card.isOverdue ? DS.Palette.danger : DS.Palette.labelSecondary)
                        .fixedSize()
                }
            }
            .padding(.horizontal, DS.Space.s10)
            .padding(.vertical, DS.Space.s8)
            .background(DS.Palette.cardBg, in: .rect(cornerRadius: DS.Radius.card))
            .overlay(RoundedRectangle(cornerRadius: DS.Radius.card).strokeBorder(DS.Palette.cardBorder, lineWidth: 1))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private var originLine: some View {
        HStack(spacing: DS.Space.s4) {
            Text(card.origin).foregroundStyle(DS.Palette.labelSecondary)
            ForEach(card.links, id: \.url) { link in
                Text("·").foregroundStyle(DS.Palette.labelSecondary)
                Link(link.label, destination: link.url)
            }
        }
        .font(DS.Typography.caption)
    }

    @ViewBuilder private var badge: some View {
        switch card.badge {
        case .new:
            Text(BriefingCopy.new)
                .font(DS.Typography.smallStrong)
                .foregroundStyle(DS.Palette.accent)
                .padding(.horizontal, DS.Space.s4)
                .overlay(RoundedRectangle(cornerRadius: DS.Radius.chip).strokeBorder(DS.Palette.accent, lineWidth: 1))
        case .reportedBefore:
            Text(BriefingCopy.reportedBefore)
                .font(DS.Typography.small)
                .foregroundStyle(DS.Palette.labelSecondary)
        case nil:
            EmptyView()
        }
    }

    // MARK: 처리함

    private var doneLine: some View {
        HStack(spacing: DS.Space.s8) {
            DueBar(bar: .none).frame(height: DueBar.lineHeight)
            ForEach(card.sources, id: \.self) { SourceChip(name: $0, faded: true) }
            Text(card.title)
                .font(DS.Typography.body)
                .strikethrough()
                .foregroundStyle(DS.Palette.labelSecondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let stateText = card.stateText {
                Text(stateText).font(DS.Typography.caption).foregroundStyle(DS.Palette.labelSecondary)
            }
            undoButton
        }
        .padding(.horizontal, DS.Space.s10)
        .padding(.vertical, DS.Space.s8)
        .background(DS.Palette.doneFill, in: .rect(cornerRadius: DS.Radius.card))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.card).strokeBorder(DS.Palette.bubbleBorder, lineWidth: 1))
    }

    private var notTodoLine: some View {
        HStack(spacing: DS.Space.s8) {
            Text(BriefingCopy.notTodoLine(card.title))
                .font(DS.Typography.body)
                .foregroundStyle(DS.Palette.labelSecondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            undoButton
        }
        .padding(.horizontal, DS.Space.s10)
        .padding(.vertical, DS.Space.s8)
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.card)
                .strokeBorder(DS.Palette.cardBorder, style: StrokeStyle(lineWidth: 1, dash: DS.Dash.card))
        )
    }

    @ViewBuilder private var undoButton: some View {
        if card.isActionable {
            Button(BriefingCopy.undo) { perform(.mark(.undo(card.ref))) }
                .controlSize(.small)
        }
    }
}

/// 항목의 출처: `업무`, `메신저`, `메일`, `Slack`.
struct SourceChip: View {
    let name: String
    var faded = false

    var body: some View {
        Text(name)
            .font(DS.Typography.smallStrong)
            .foregroundStyle(faded ? DS.Palette.labelSecondary : DS.Palette.labelPrimary)
            // 디자인시스템 SourceChip의 좌우 5pt. 간격 토큰에는 5가 없다.
            .padding(.horizontal, 5)
            .overlay(RoundedRectangle(cornerRadius: DS.Radius.chip).strokeBorder(DS.Palette.labelSecondary, lineWidth: 1))
            .fixedSize()
    }
}

/// 왼쪽 막대. 기한이 있으면 실선, 지나면 빨간 점선, 없으면 회색.
private struct DueBar: View {
    let bar: TodoCard.Bar

    /// 막대 굵기. 디자인시스템 TodoCard의 4pt.
    private static let width: CGFloat = 4
    /// 한 줄 카드와 처리함 줄에서의 막대 높이.
    static let lineHeight: CGFloat = 20
    /// 기한 지남 점선. 막대 굵기에 맞춘 간격이며 `DS.Dash`에는 막대용 값이 없다.
    private static let overdueDash: [CGFloat] = [5, 3]

    var body: some View {
        switch bar {
        case .due:
            RoundedRectangle(cornerRadius: DS.Radius.bar).fill(DS.Palette.barDueCard).frame(width: Self.width)
        case .none:
            RoundedRectangle(cornerRadius: DS.Radius.bar).fill(DS.Palette.barNoneCard).frame(width: Self.width)
        case .overdue:
            VerticalLine()
                .stroke(DS.Palette.danger, style: StrokeStyle(lineWidth: Self.width, dash: Self.overdueDash))
                .frame(width: Self.width)
        }
    }
}

private struct VerticalLine: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        }
    }
}

private struct CardFrame: ViewModifier {
    let isOverdue: Bool

    func body(content: Content) -> some View {
        content
            .padding(DS.Space.s10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DS.Palette.cardBg, in: .rect(cornerRadius: DS.Radius.card))
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.card)
                    .strokeBorder(isOverdue ? DS.Palette.cardOverdueBorder : DS.Palette.cardBorder, lineWidth: 1)
            )
    }
}
