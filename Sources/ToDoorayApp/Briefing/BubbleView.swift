// Author: JunyoungJung · 2026-12-02
import Briefing
import SwiftUI

/// 브리핑 한 번의 묶음 (디자인시스템 BriefingThread). 버블로 감싸지 않고 왼쪽 세로선 하나로 묶는다.
/// 안에는 할 일 카드와 `MessageBox`만 두고, 상자 안에 상자를 넣지 않는다.
/// `title`이 있으면 제목 아래에 라벨을 쓰고(실시간 브리핑), 없으면 라벨만 맨 위에 쓴다.
struct BriefingThread<Content: View>: View {
    let label: String
    var title: String?
    /// '여기부터 새 브리핑' 뒤의 묶음이면 세로선을 강조색으로 긋는다.
    var emphasized = false
    /// 있으면 라벨 오른쪽에 '접기'를 둔다. 펼친 예전 전체 브리핑에만 쓴다.
    var collapse: (() -> Void)?
    @ViewBuilder let content: Content

    private static var lineWidth: CGFloat { 2 }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s8) {
            head
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, Self.lineWidth + DS.Space.s10)
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(emphasized ? DS.Palette.noteLineAccent : DS.Palette.noteLine)
                .frame(width: Self.lineWidth)
        }
    }

    @ViewBuilder private var head: some View {
        if let title {
            VStack(alignment: .leading, spacing: DS.Space.s2) {
                Text(title).font(DS.Typography.title)
                ThreadLabel(text: label)
            }
        } else {
            HStack {
                ThreadLabel(text: label)
                Spacer()
                if let collapse {
                    Button(BriefingCopy.collapse, action: collapse)
                        .buttonStyle(.link)
                        .font(DS.Typography.caption)
                }
            }
        }
    }
}

/// 묶음의 `브리핑 · 실시간 · 11:20`.
private struct ThreadLabel: View {
    let text: String

    var body: some View {
        Text(text).font(DS.Typography.caption).foregroundStyle(DS.Palette.labelSecondary)
    }
}

/// 묶음 안의 메시지 상자 (디자인시스템 MessageBox). 머리·처리한 일·대화 요약·확인 범위·메모리 질문을 하나씩 담는다.
struct MessageBox<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s6) {
            content
        }
        .padding(DS.Space.s10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.Palette.bubbleBg, in: RoundedRectangle(cornerRadius: DS.Radius.card))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.card).strokeBorder(DS.Palette.bubbleBorder, lineWidth: DS.Stroke.thin))
    }
}

/// 메시지 상자 제목 (14 semibold).
struct MessageBoxTitle: View {
    let text: String

    var body: some View {
        Text(text).font(DS.Typography.headline)
    }
}

/// 묶음 안의 소제목 `미처리 할 일 2건` (디자인시스템 ThreadHeading).
private struct ThreadHeading: View {
    let text: String

    var body: some View {
        Text(text)
            .font(DS.Typography.captionStrong)
            .foregroundStyle(DS.Palette.labelSecondary)
            .padding(.top, DS.Space.s4)
    }
}

struct RealtimeBubbleView: View {
    let bubble: RealtimeBubble
    var emphasized = false
    let perform: (TranscriptAction) -> Void

    var body: some View {
        BriefingThread(label: bubble.label, title: bubble.title, emphasized: emphasized) {
            ForEach(bubble.cards) { card in
                TodoCardView(card: card, perform: perform)
            }
        }
    }
}

struct CarriedOverView: View {
    let group: CarriedOver
    let perform: (TranscriptAction) -> Void

    var body: some View {
        BriefingThread(label: group.label) {
            ForEach(group.cards) { card in
                TodoCardView(card: card, perform: perform)
            }
        }
    }
}

/// 전체 브리핑. 머리, 미처리 할 일, 처리한 일, 대화 요약, 확인 범위를 한 묶음으로 보여 준다.
/// 할 일은 소제목 아래 카드로, 나머지는 메시지 상자 하나씩이다.
struct FullBubbleView: View {
    let bubble: FullBubble
    var emphasized = false
    let perform: (TranscriptAction) -> Void

    @State private var digestsOpen = true

    var body: some View {
        BriefingThread(
            label: bubble.label,
            emphasized: emphasized,
            collapse: bubble.canCollapse ? { perform(.toggleFull(bubble.id)) } : nil
        ) {
            MessageBox {
                MessageBoxTitle(text: bubble.headline)
                ChipRow(chips: bubble.chips)
            }
            ThreadHeading(text: bubble.todosTitle)
            ForEach(bubble.cards) { card in
                TodoCardView(card: card, perform: perform)
            }
            if let handledTitle = bubble.handledTitle {
                MessageBox {
                    MessageBoxTitle(text: handledTitle)
                    ForEach(Array(bubble.handled.enumerated()), id: \.offset) { _, line in
                        HandledLineView(line: line, perform: perform)
                    }
                }
            }
            if let digestSummary = bubble.digestSummary {
                MessageBox {
                    digestHeader(summary: digestSummary)
                    if digestsOpen {
                        ForEach(Array(bubble.digests.enumerated()), id: \.offset) { index, digest in
                            if index > 0 { Divider() }
                            DigestLine(digest: digest, perform: perform)
                        }
                    }
                }
            }
            MessageBox {
                MessageBoxTitle(text: BriefingCopy.coverage)
                ForEach(bubble.coverage, id: \.self) { line in
                    Text(line).font(DS.Typography.caption).foregroundStyle(DS.Palette.labelSecondary)
                }
            }
        }
    }

    private func digestHeader(summary: String) -> some View {
        Button { digestsOpen.toggle() } label: {
            HStack(spacing: DS.Space.s6) {
                Image(systemName: digestsOpen ? "chevron.down" : "chevron.right")
                    .font(DS.Typography.glyphSmall)
                    .foregroundStyle(DS.Palette.labelSecondary)
                    .frame(width: 12)
                MessageBoxTitle(text: BriefingCopy.digests)
                Text(summary).font(DS.Typography.caption).foregroundStyle(DS.Palette.labelSecondary)
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityValue(digestsOpen ? "펼침" : "접힘")
    }
}

/// 처리한 일 한 줄. 출처 칩 뒤에 '요약. 근거 (장소)'를 쓴다 (디자인시스템 HandledLine).
/// 원문이 있으면 글을 눌러 첫 원문을 연다.
private struct HandledLineView: View {
    let line: FullBubble.HandledLine
    let perform: (TranscriptAction) -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Space.s6) {
            ForEach(line.sources, id: \.self) { SourceChip(source: $0) }
            if let url = line.link {
                OriginalLink(text: line.text, font: DS.Typography.briefingBody) { perform(.openSource(url)) }
            } else {
                Text(line.text).font(DS.Typography.briefingBody)
            }
        }
    }
}

/// 대화 요약 한 건. 윗줄은 출처 칩과 굵은 장소 이름, 아래는 요약이다 (디자인시스템 DigestCard).
/// 테두리 없이 메시지 상자 안에 두고, 여러 건은 구분선으로 나눈다. 원문이 있으면 장소 이름을 눌러 그 대화를 연다.
private struct DigestLine: View {
    let digest: FullBubble.DigestRow
    let perform: (TranscriptAction) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s4) {
            HStack(spacing: DS.Space.s6) {
                SourceChip(source: digest.source)
                place.lineLimit(1)
            }
            Text(digest.text)
                .font(DS.Typography.briefingBody)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, DS.Space.s4)
    }

    @ViewBuilder private var place: some View {
        if let url = digest.link {
            OriginalLink(text: digest.place, font: DS.Typography.headline) { perform(.openSource(url)) }
        } else {
            Text(digest.place).font(DS.Typography.headline)
        }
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

/// 만드는 중인 브리핑 (와이어프레임 01-8 C-2). 묶음의 세로선을 강조색으로 긋고, 메시지 상자 안에
/// 단계 목록을 둔다. 실행이 끝나면 이 자리에 브리핑이 온다.
struct ProgressBubbleView: View {
    let bubble: ProgressBubble

    var body: some View {
        BriefingThread(label: bubble.label, emphasized: true) {
            MessageBox {
                HStack(alignment: .firstTextBaseline, spacing: DS.Space.s6) {
                    MessageBoxTitle(text: bubble.title)
                    Text(bubble.detail)
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Palette.labelSecondary)
                        .monospacedDigit()
                }
                ForEach(bubble.steps) { step in
                    StepRow(step: step)
                }
            }
        }
    }
}

/// 단계 한 줄 (디자인시스템 StepRow). 끝난 단계는 체크, 지금 단계는 도는 고리, 남은 단계는 빈 고리다.
private struct StepRow: View {
    let step: ProgressBubble.Step

    var body: some View {
        HStack(spacing: DS.Space.s8) {
            StepMark(state: step.state)
            Text(step.name)
                .font(step.state == .now ? DS.Typography.bodyStrong : DS.Typography.body)
                .foregroundStyle(nameStyle)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let meta = step.meta {
                Text(meta)
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Palette.labelSecondary)
                    .monospacedDigit()
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var nameStyle: AnyShapeStyle {
        switch step.state {
        case .done: AnyShapeStyle(DS.Palette.labelSecondary)
        case .now: AnyShapeStyle(DS.Palette.labelPrimary)
        case .waiting: AnyShapeStyle(DS.Palette.labelTertiary)
        }
    }
}

/// 단계 표시 14pt 원. 동작 줄이기를 켜면 고리가 돌지 않는다.
private struct StepMark: View {
    let state: RunProgress.ItemState

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let size: CGFloat = 14
    /// 고리가 한 바퀴 도는 시간(디자인시스템 0.9초).
    private static let turn: TimeInterval = 0.9

    var body: some View {
        switch state {
        case .done:
            Circle()
                .fill(DS.Palette.accent)
                .overlay(
                    Image(systemName: "checkmark")
                        .font(.system(size: 7, weight: .heavy))
                        .foregroundStyle(DS.Palette.onAccent)
                )
                .frame(width: Self.size, height: Self.size)
        case .now:
            // 시각으로 각도를 정해, 목록을 스크롤해 다시 그려도 멈추지 않는다.
            TimelineView(.animation(paused: reduceMotion)) { context in
                let turned = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: Self.turn) / Self.turn
                Circle()
                    .trim(from: 0, to: 0.75)
                    .stroke(DS.Palette.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .frame(width: Self.size - 2, height: Self.size - 2)
                    .rotationEffect(.degrees(reduceMotion ? 0 : turned * 360))
            }
            .frame(width: Self.size, height: Self.size)
        case .waiting:
            Circle()
                .strokeBorder(DS.Palette.divider, lineWidth: 1.5)
                .frame(width: Self.size, height: Self.size)
        }
    }
}
