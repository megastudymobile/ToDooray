// Author: JunyoungJung · 2026-12-02
import SwiftUI

/// 모든 버블이 함께 쓰는 색. 라이트·다크 모드는 시스템을 따른다.
enum BubbleStyle {
    static let background = Color.primary.opacity(0.05)
    static let border = Color.primary.opacity(0.14)
    static let cardBackground = Color(nsColor: .textBackgroundColor)
    static let cardBorder = Color.primary.opacity(0.28)
}

/// 브리핑이 보낸 버블. 받은 메시지처럼 왼쪽에 둔다. `tail`이 false면 왼쪽 위 모서리를 덜 둥글게
/// 해서 전체 브리핑 하나의 버블들이 한 묶음으로 보이게 한다.
private struct BriefingBubble<Content: View>: View {
    /// 오른쪽에 남기는 여백. 내가 보낸 버블로 보이지 않게 한다.
    var trailingRoom: CGFloat = 32
    var tail = true
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            content
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BubbleStyle.background, in: shape)
        .overlay(shape.strokeBorder(BubbleStyle.border, lineWidth: 1))
        .padding(.trailing, trailingRoom)
    }

    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: tail ? 14 : 4, bottomLeadingRadius: 4, bottomTrailingRadius: 14, topTrailingRadius: 14)
    }
}

/// 버블 위의 `브리핑 · 실시간 · 11:20`.
private struct BubbleLabel: View {
    let text: String

    var body: some View {
        Text(text).font(.system(size: 12)).foregroundStyle(.secondary)
    }
}

private struct BubbleTitle: View {
    let text: String
    var size: CGFloat = 13

    var body: some View {
        Text(text).font(.system(size: size, weight: .semibold))
    }
}

struct RealtimeBubbleView: View {
    let bubble: RealtimeBubble
    let perform: (TranscriptAction) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            BubbleLabel(text: bubble.label)
            BriefingBubble {
                BubbleTitle(text: bubble.title)
                ForEach(bubble.cards) { card in
                    TodoCardView(card: card, perform: perform)
                }
            }
        }
    }
}

struct CarriedOverView: View {
    let group: CarriedOver
    let perform: (TranscriptAction) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            BubbleLabel(text: group.label)
            BriefingBubble {
                ForEach(group.cards) { card in
                    TodoCardView(card: card, perform: perform)
                }
            }
        }
    }
}

/// 전체 브리핑. 머리말, 할 일, 처리한 일, 대화 요약, 확인 범위를 한 묶음으로 보여 준다.
struct FullBubbleView: View {
    let bubble: FullBubble
    let perform: (TranscriptAction) -> Void

    @State private var digestsOpen = true

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                BubbleLabel(text: bubble.label)
                Spacer()
                if bubble.canCollapse {
                    Button(BriefingCopy.collapse) { perform(.toggleFull(bubble.id)) }
                        .buttonStyle(.link)
                        .font(.system(size: 12))
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                BriefingBubble(trailingRoom: 16) {
                    BubbleTitle(text: bubble.headline, size: 14)
                    ChipRow(chips: bubble.chips)
                }
                BriefingBubble(trailingRoom: 16, tail: false) {
                    BubbleTitle(text: bubble.todosTitle)
                    ForEach(bubble.cards) { card in
                        TodoCardView(card: card, perform: perform)
                    }
                }
                if let handledTitle = bubble.handledTitle {
                    BriefingBubble(trailingRoom: 16, tail: false) {
                        BubbleTitle(text: handledTitle)
                        ForEach(Array(bubble.handled.enumerated()), id: \.offset) { _, line in
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                ForEach(line.sources, id: \.self) { SourceChip(name: $0) }
                                Text(line.text).font(.system(size: 13))
                            }
                        }
                    }
                }
                if let digestSummary = bubble.digestSummary {
                    BriefingBubble(trailingRoom: 16, tail: false) {
                        digestHeader(summary: digestSummary)
                        if digestsOpen {
                            ForEach(Array(bubble.digests.enumerated()), id: \.offset) { _, group in
                                Text(group.source).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                                ForEach(Array(group.lines.enumerated()), id: \.offset) { _, line in
                                    Text("\(Text(line.place).bold()) \(line.text)")
                                        .font(.system(size: 13))
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                }
                BriefingBubble(trailingRoom: 16, tail: false) {
                    Text(BriefingCopy.coverage).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                    ForEach(bubble.coverage, id: \.self) { line in
                        Text(line).font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func digestHeader(summary: String) -> some View {
        Button { digestsOpen.toggle() } label: {
            HStack(spacing: 6) {
                Image(systemName: digestsOpen ? "chevron.down" : "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .frame(width: 12)
                BubbleTitle(text: BriefingCopy.digests)
                Text(summary).font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityValue(digestsOpen ? "펼침" : "접힘")
    }
}

private struct ChipRow: View {
    let chips: [FullBubble.Chip]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(chips, id: \.text) { chip in
                Text(chip.text)
                    .font(.system(size: 12, weight: chip.style == .strong ? .semibold : .regular))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 1)
                    .overlay(
                        Capsule().strokeBorder(
                            chip.style == .strong ? Color.primary : Color.secondary,
                            style: StrokeStyle(lineWidth: 1, dash: chip.style == .dashed ? [3, 2] : [])
                        )
                    )
            }
        }
    }
}

/// 내가 누른 행동. 보낸 메시지처럼 오른쪽에 둔다.
struct ActionBubbleView: View {
    let bubble: ActionBubble

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(bubble.text)
                .font(.system(size: 13))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    Color.accentColor,
                    in: UnevenRoundedRectangle(topLeadingRadius: 14, bottomLeadingRadius: 14, bottomTrailingRadius: 4, topTrailingRadius: 14)
                )
            Text(bubble.time).font(.system(size: 12)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}
