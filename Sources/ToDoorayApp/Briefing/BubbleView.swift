// Author: JunyoungJung · 2026-12-02
import Briefing
import SwiftUI

/// 브리핑이 보낸 버블. 받은 메시지처럼 왼쪽에 둔다. `tail`이 false면 왼쪽 위 모서리를 덜 둥글게
/// 해서 전체 브리핑 하나의 버블들이 한 묶음으로 보이게 한다.
struct BriefingBubble<Content: View>: View {
    /// 오른쪽에 남기는 여백. 내가 보낸 버블로 보이지 않게 한다.
    var trailingRoom: CGFloat = DS.Space.s32
    var tail = true
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s8) {
            content
        }
        .padding(DS.Space.s10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.Palette.bubbleBg, in: shape)
        .overlay(shape.strokeBorder(DS.Palette.bubbleBorder, lineWidth: DS.Stroke.thin))
        .padding(.trailing, trailingRoom)
    }

    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: tail ? DS.Radius.bubble : DS.Radius.chip,
            bottomLeadingRadius: DS.Radius.chip,
            bottomTrailingRadius: DS.Radius.bubble,
            topTrailingRadius: DS.Radius.bubble
        )
    }
}

/// 버블 위의 `브리핑 · 실시간 · 11:20`.
struct BubbleLabel: View {
    let text: String

    var body: some View {
        Text(text).font(DS.Typography.caption).foregroundStyle(DS.Palette.labelSecondary)
    }
}

/// 버블 제목. 전체 브리핑 머리는 `DS.Typography.title`로 한 단계 크게 쓴다.
struct BubbleTitle: View {
    let text: String
    var font: Font = DS.Typography.headline

    var body: some View {
        Text(text).font(font)
    }
}

struct RealtimeBubbleView: View {
    let bubble: RealtimeBubble
    let perform: (TranscriptAction) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s4) {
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
        VStack(alignment: .leading, spacing: DS.Space.s4) {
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

    /// 전체 브리핑 묶음의 오른쪽 여백. 디자인시스템 Bubble의 `room="16"`.
    private let room = DS.Space.s16

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s4) {
            HStack {
                BubbleLabel(text: bubble.label)
                Spacer()
                if bubble.canCollapse {
                    Button(BriefingCopy.collapse) { perform(.toggleFull(bubble.id)) }
                        .buttonStyle(.link)
                        .font(DS.Typography.caption)
                }
            }
            VStack(alignment: .leading, spacing: DS.Space.s6) {
                BriefingBubble(trailingRoom: room) {
                    BubbleTitle(text: bubble.headline, font: DS.Typography.title)
                    ChipRow(chips: bubble.chips)
                }
                BriefingBubble(trailingRoom: room, tail: false) {
                    BubbleTitle(text: bubble.todosTitle)
                    ForEach(bubble.cards) { card in
                        TodoCardView(card: card, perform: perform)
                    }
                }
                if let handledTitle = bubble.handledTitle {
                    BriefingBubble(trailingRoom: room, tail: false) {
                        BubbleTitle(text: handledTitle)
                        ForEach(Array(bubble.handled.enumerated()), id: \.offset) { _, line in
                            HStack(alignment: .firstTextBaseline, spacing: DS.Space.s6) {
                                ForEach(line.sources, id: \.self) { SourceChip(source: $0) }
                                Text(line.text).font(DS.Typography.briefingBody)
                            }
                        }
                    }
                }
                if let digestSummary = bubble.digestSummary {
                    BriefingBubble(trailingRoom: room, tail: false) {
                        digestHeader(summary: digestSummary)
                        if digestsOpen {
                            ForEach(Array(bubble.digests.enumerated()), id: \.offset) { _, digest in
                                DigestCard(digest: digest)
                            }
                        }
                    }
                }
                BriefingBubble(trailingRoom: room, tail: false) {
                    Text(BriefingCopy.coverage)
                        .font(DS.Typography.captionStrong)
                        .foregroundStyle(DS.Palette.labelSecondary)
                    ForEach(bubble.coverage, id: \.self) { line in
                        Text(line).font(DS.Typography.caption).foregroundStyle(DS.Palette.labelSecondary)
                    }
                }
            }
        }
    }

    private func digestHeader(summary: String) -> some View {
        Button { digestsOpen.toggle() } label: {
            HStack(spacing: DS.Space.s6) {
                Image(systemName: digestsOpen ? "chevron.down" : "chevron.right")
                    .font(DS.Typography.glyphSmall)
                    .frame(width: 12)
                BubbleTitle(text: BriefingCopy.digests)
                Text(summary).font(DS.Typography.caption).foregroundStyle(DS.Palette.labelSecondary)
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityValue(digestsOpen ? "펼침" : "접힘")
    }
}

/// 대화 요약 카드. 윗줄은 출처 칩과 굵은 장소 이름, 아래는 요약이다.
/// 할 일 카드와 달리 막대·버튼·배지가 없는 참고용 카드다 (디자인시스템 DigestCard).
private struct DigestCard: View {
    let digest: Digest

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s4) {
            HStack(spacing: DS.Space.s6) {
                SourceChip(source: digest.source)
                Text(digest.place)
                    .font(DS.Typography.headline)
                    .lineLimit(1)
            }
            Text(digest.text)
                .font(DS.Typography.briefingBody)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(DS.Space.s10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.Palette.bubbleBg, in: RoundedRectangle(cornerRadius: DS.Radius.card))
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.card)
                .strokeBorder(DS.Palette.bubbleBorder, lineWidth: DS.Stroke.thin)
        )
    }
}

/// 전체 브리핑 머리의 요약 칩. 미처리 수는 굵은 실선, 처리 수는 흐린 실선, 확인 못 한 출처는 점선이다.
private struct ChipRow: View {
    let chips: [FullBubble.Chip]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: DS.Space.s6) {
                chipLabels(chips[...])
            }
            VStack(alignment: .leading, spacing: DS.Space.s6) {
                HStack(spacing: DS.Space.s6) {
                    chipLabels(chips.prefix(2))
                }
                chipLabels(chips.dropFirst(2))
            }
        }
    }

    private func chipLabels(_ chips: ArraySlice<FullBubble.Chip>) -> some View {
        ForEach(chips, id: \.text) { chip in
            Text(chip.text)
                .font(chip.style == .strong ? DS.Typography.bodyStrong : DS.Typography.body)
                .foregroundStyle(textColor(chip.style))
                .padding(.horizontal, DS.Space.s10)
                .padding(.vertical, DS.Space.s2)
                .overlay(
                    Capsule().strokeBorder(
                        chip.style == .strong ? DS.Palette.labelPrimary : DS.Palette.labelSecondary,
                        style: StrokeStyle(lineWidth: DS.Stroke.thin, dash: chip.style == .dashed ? DS.Dash.chip : [])
                    )
                )
        }
    }

    /// 처리 수 칩만 흐린 글자로 쓴다. 미처리 수와 확인 못 한 출처는 기본 글자다.
    private func textColor(_ style: FullBubble.Chip.Style) -> Color {
        switch style {
        case .strong, .dashed: DS.Palette.labelPrimary
        case .plain: DS.Palette.labelSecondary
        }
    }
}

/// 내가 누른 행동. 보낸 메시지처럼 오른쪽에 둔다.
struct ActionBubbleView: View {
    let bubble: ActionBubble

    var body: some View {
        VStack(alignment: .trailing, spacing: DS.Space.s4) {
            Text(bubble.text)
                .font(DS.Typography.briefingBody)
                // 강조색 위 글자(디자인시스템 `on-accent`). 팔레트 토큰에는 없어 흰색을 쓴다.
                .foregroundStyle(DS.Palette.onAccent)
                .padding(.horizontal, DS.Space.s12)
                .padding(.vertical, DS.Space.s8)
                .background(
                    DS.Palette.accent,
                    in: UnevenRoundedRectangle(
                        topLeadingRadius: DS.Radius.bubble,
                        bottomLeadingRadius: DS.Radius.bubble,
                        bottomTrailingRadius: DS.Radius.chip,
                        topTrailingRadius: DS.Radius.bubble
                    )
                )
            Text(bubble.time).font(DS.Typography.caption).foregroundStyle(DS.Palette.labelSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}
