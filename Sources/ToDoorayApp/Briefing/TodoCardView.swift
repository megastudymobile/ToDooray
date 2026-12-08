// Author: JunyoungJung · 2026-12-02
import AppKit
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
                fullHeading
                if let due = card.due {
                    Text(due)
                        .font(card.isOverdue ? DS.Typography.captionStrong : DS.Typography.caption)
                        .foregroundStyle(card.isOverdue ? DS.Palette.danger : DS.Palette.labelSecondary)
                }
                Text(card.nextAction)
                    .font(DS.Typography.briefingBody)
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

    private var fullHeading: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: DS.Space.s6) {
                ForEach(card.sources, id: \.self) { SourceChip(source: $0) }
                fullTitle
                badge
            }
            VStack(alignment: .leading, spacing: DS.Space.s4) {
                HStack(spacing: DS.Space.s6) {
                    ForEach(card.sources, id: \.self) { SourceChip(source: $0) }
                }
                HStack(alignment: .firstTextBaseline, spacing: DS.Space.s6) {
                    fullTitle
                    badge
                }
            }
        }
    }

    /// 원문이 있으면 제목을 눌러 첫 원문을 연다(디자인시스템 TodoCard). 원문이 없으면 글자일 뿐이다.
    @ViewBuilder private var fullTitle: some View {
        if let url = card.titleLink {
            TitleLink(title: card.title) { perform(.openSource(url)) }
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Text(card.title)
                .font(DS.Typography.title)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var compactLine: some View {
        Button { expanded = true } label: {
            // 칩·제목·기한이 한 줄에 들어가지 않으면 기한을 둘째 줄로 내린다.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DS.Space.s8) {
                    DueBar(bar: card.bar).frame(height: DueBar.lineHeight)
                    compactHeading
                    if let due = card.due {
                        // 기한은 자르지 않고, 좁으면 제목을 줄인다.
                        compactDue(due).fixedSize()
                    }
                }
                // 막대가 두 줄 높이를 채운다.
                HStack(spacing: DS.Space.s8) {
                    DueBar(bar: card.bar).frame(maxHeight: .infinity)
                    VStack(alignment: .leading, spacing: DS.Space.s4) {
                        compactHeading
                        if let due = card.due { compactDue(due) }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, DS.Space.s10)
            .padding(.vertical, DS.Space.s8)
            .background(DS.Palette.cardBg, in: .rect(cornerRadius: DS.Radius.card))
            .overlay(RoundedRectangle(cornerRadius: DS.Radius.card).strokeBorder(DS.Palette.cardBorder, lineWidth: DS.Stroke.thin))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private var compactHeading: some View {
        HStack(spacing: DS.Space.s8) {
            ForEach(card.sources, id: \.self) { SourceChip(source: $0) }
            Text(card.title)
                .font(DS.Typography.headline)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func compactDue(_ due: String) -> some View {
        Text(due)
            .font(DS.Typography.caption)
            .foregroundStyle(card.isOverdue ? DS.Palette.danger : DS.Palette.labelSecondary)
    }

    private var originLine: some View {
        HStack(spacing: DS.Space.s4) {
            Text(card.origin).foregroundStyle(DS.Palette.labelSecondary)
            ForEach(card.links, id: \.url) { link in
                Text("·").foregroundStyle(DS.Palette.labelSecondary)
                Button(link.label) { perform(.openSource(link.url)) }
                    .buttonStyle(.link)
            }
        }
        .font(DS.Typography.caption)
    }

    @ViewBuilder private var badge: some View {
        switch card.badge {
        case .new:
            Text(BriefingCopy.new)
                .font(DS.Typography.captionStrong)
                .foregroundStyle(DS.Palette.accent)
                .padding(.horizontal, DS.Space.s6)
                .padding(.vertical, DS.Space.s2)
                .overlay(RoundedRectangle(cornerRadius: DS.Radius.chip).strokeBorder(DS.Palette.accent, lineWidth: DS.Stroke.thin))
        case .reportedBefore:
            Text(BriefingCopy.reportedBefore)
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Palette.labelSecondary)
        case nil:
            EmptyView()
        }
    }

    // MARK: 처리함

    private var doneLine: some View {
        // 칩·제목·처리 시각·되돌리기가 한 줄에 들어가지 않으면 처리 시각과 되돌리기를 둘째 줄로 내린다.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: DS.Space.s8) {
                DueBar(bar: .none).frame(height: DueBar.lineHeight)
                doneHeading
                doneState
                undoButton
            }
            // 막대가 두 줄 높이를 채운다.
            HStack(spacing: DS.Space.s8) {
                DueBar(bar: .none).frame(maxHeight: .infinity)
                VStack(alignment: .leading, spacing: DS.Space.s4) {
                    doneHeading
                    HStack(spacing: DS.Space.s8) {
                        doneState
                        Spacer(minLength: 0)
                        undoButton
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, DS.Space.s10)
        .padding(.vertical, DS.Space.s8)
        .background(DS.Palette.doneFill, in: .rect(cornerRadius: DS.Radius.card))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.card).strokeBorder(DS.Palette.bubbleBorder, lineWidth: DS.Stroke.thin))
    }

    private var doneHeading: some View {
        HStack(spacing: DS.Space.s8) {
            ForEach(card.sources, id: \.self) { SourceChip(source: $0, faded: true) }
            Text(card.title)
                .font(DS.Typography.briefingBody)
                .strikethrough()
                .foregroundStyle(DS.Palette.labelSecondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var doneState: some View {
        if let stateText = card.stateText {
            Text(stateText).font(DS.Typography.caption).foregroundStyle(DS.Palette.labelSecondary).fixedSize()
        }
    }

    private var notTodoLine: some View {
        HStack(spacing: DS.Space.s8) {
            Text(BriefingCopy.notTodoLine(card.title))
                .font(DS.Typography.briefingBody)
                .foregroundStyle(DS.Palette.labelSecondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            undoButton
        }
        .padding(.horizontal, DS.Space.s10)
        .padding(.vertical, DS.Space.s8)
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.card)
                .strokeBorder(DS.Palette.cardBorder, style: StrokeStyle(lineWidth: DS.Stroke.thin, dash: DS.Dash.card))
        )
    }

    @ViewBuilder private var undoButton: some View {
        if card.isActionable {
            Button(BriefingCopy.undo) { perform(.mark(.undo(card.ref))) }
                .controlSize(.small)
        }
    }
}

/// 왼쪽 막대. 기한이 있으면 실선, 지나면 빨간 점선, 없으면 회색.
private struct DueBar: View {
    let bar: TodoCard.Bar

    /// 막대 굵기. 디자인시스템 TodoCard의 4pt.
    private static let width: CGFloat = 4
    /// 한 줄 카드와 처리함 줄에서의 막대 높이.
    static let lineHeight: CGFloat = 20

    var body: some View {
        switch bar {
        case .due:
            RoundedRectangle(cornerRadius: DS.Radius.bar).fill(DS.Palette.barDueCard).frame(width: Self.width)
        case .none:
            RoundedRectangle(cornerRadius: DS.Radius.bar).fill(DS.Palette.barNoneCard).frame(width: Self.width)
        case .overdue:
            VerticalLine()
                .stroke(DS.Palette.danger, style: StrokeStyle(lineWidth: Self.width, dash: DS.Dash.bar))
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
                    .strokeBorder(isOverdue ? DS.Palette.cardOverdueBorder : DS.Palette.cardBorder, lineWidth: DS.Stroke.thin)
            )
    }
}

/// 누를 수 있는 카드 제목. 마우스를 올리면 밑줄과 손가락 커서를 보인다.
private struct TitleLink: View {
    let title: String
    let open: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            Text(title)
                .font(DS.Typography.title)
                .underline(hovering)
                .multilineTextAlignment(.leading)
        }
        .buttonStyle(.plain)
        .help(BriefingCopy.openOriginal)
        .onHover { inside in
            hovering = inside
            if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        }
        .onDisappear {
            // 마우스를 올린 채 카드가 사라지면 밀어 넣은 커서를 되돌린다.
            if hovering { NSCursor.pop() }
        }
    }
}
