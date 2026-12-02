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
        HStack(alignment: .top, spacing: 10) {
            DueBar(bar: card.bar)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    ForEach(card.sources, id: \.self) { SourceChip(name: $0) }
                    Text(card.title)
                        .font(.system(size: 14, weight: .semibold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    badge
                }
                if let due = card.due {
                    Text(due)
                        .font(.system(size: 12, weight: card.isOverdue ? .semibold : .regular))
                        .foregroundStyle(card.isOverdue ? Color.red : Color.secondary)
                }
                Text(card.nextAction)
                    .font(.system(size: 13))
                    .fixedSize(horizontal: false, vertical: true)
                originLine
                if card.isActionable {
                    HStack(spacing: 6) {
                        Button(BriefingCopy.markDone) { perform(.mark(.done(card.ref))) }
                        Button(BriefingCopy.markNotTodo) { perform(.mark(.notTodo(card.ref))) }
                    }
                    .controlSize(.small)
                    .padding(.top, 2)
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
            HStack(spacing: 8) {
                DueBar(bar: card.bar).frame(height: 20)
                ForEach(card.sources, id: \.self) { SourceChip(name: $0) }
                Text(card.title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let due = card.due {
                    // 기한은 자르지 않고, 좁으면 제목을 줄인다.
                    Text(due)
                        .font(.system(size: 12))
                        .foregroundStyle(card.isOverdue ? Color.red : Color.secondary)
                        .fixedSize()
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(BubbleStyle.cardBackground, in: .rect(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(BubbleStyle.cardBorder, lineWidth: 1))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private var originLine: some View {
        HStack(spacing: 4) {
            Text(card.origin).foregroundStyle(.secondary)
            ForEach(card.links, id: \.url) { link in
                Text("·").foregroundStyle(.secondary)
                Link(link.label, destination: link.url)
            }
        }
        .font(.system(size: 12))
    }

    @ViewBuilder private var badge: some View {
        switch card.badge {
        case .new:
            Text(BriefingCopy.new)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 4)
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.accentColor, lineWidth: 1))
        case .reportedBefore:
            Text(BriefingCopy.reportedBefore)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        case nil:
            EmptyView()
        }
    }

    // MARK: 처리함

    private var doneLine: some View {
        HStack(spacing: 8) {
            DueBar(bar: .none).frame(height: 20)
            ForEach(card.sources, id: \.self) { SourceChip(name: $0, faded: true) }
            Text(card.title)
                .font(.system(size: 13))
                .strikethrough()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let stateText = card.stateText {
                Text(stateText).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            undoButton
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.03), in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(BubbleStyle.border, lineWidth: 1))
    }

    private var notTodoLine: some View {
        HStack(spacing: 8) {
            Text(BriefingCopy.notTodoLine(card.title))
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            undoButton
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(BubbleStyle.cardBorder, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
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
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(faded ? Color.secondary : Color.primary)
            .padding(.horizontal, 5)
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.secondary, lineWidth: 1))
            .fixedSize()
    }
}

/// 왼쪽 막대. 기한이 있으면 실선, 지나면 빨간 점선, 없으면 회색.
private struct DueBar: View {
    let bar: TodoCard.Bar

    var body: some View {
        switch bar {
        case .due:
            RoundedRectangle(cornerRadius: 2).fill(Color.primary).frame(width: 4)
        case .none:
            RoundedRectangle(cornerRadius: 2).fill(Color.secondary.opacity(0.4)).frame(width: 4)
        case .overdue:
            VerticalLine()
                .stroke(Color.red, style: StrokeStyle(lineWidth: 4, dash: [5, 3]))
                .frame(width: 4)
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
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(BubbleStyle.cardBackground, in: .rect(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(isOverdue ? Color.red.opacity(0.7) : BubbleStyle.cardBorder, lineWidth: 1)
            )
    }
}
