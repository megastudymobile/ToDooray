// Author: JunyoungJung · 2026-12-09
import SwiftUI

/// 눌러서 원문을 여는 영역. 할 일 카드, 처리한 일 줄, 대화 요약에 쓴다.
/// 업무 행처럼 마우스를 올린 동안 `hovering`이 참이 되고, 칠하는 일은 영역마다 다르게 한다.
/// 원문이 없으면(`open`이 nil) 누를 수 없는 그냥 영역이다.
/// 안에 있는 버튼(처리함·할 일 아님·원문 링크)은 이 탭보다 먼저 눌린다.
struct OriginalTarget: ViewModifier {
    let open: (() -> Void)?
    @Binding var hovering: Bool

    func body(content: Content) -> some View {
        if let open {
            content
                .contentShape(.rect)
                .onTapGesture(perform: open)
                .onHover { hovering = $0 }
                .help(BriefingCopy.openOriginal)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(named: BriefingCopy.openOriginal, open)
        } else {
            content
        }
    }
}

/// 메시지 상자 안의 한 줄(처리한 일·대화 요약). 업무 행처럼 둘레에 여백을 두고 칠하며, 그 여백만큼 바깥으로 되돌려 글 위치는 그대로 둔다.
struct OriginalRow: ViewModifier {
    let open: (() -> Void)?

    /// 칠하는 여백. 업무 행(TaskRow)과 같은 값이다.
    private static let horizontalInset = DS.Space.s6
    private static let verticalInset = DS.Space.s4

    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Self.horizontalInset)
            .padding(.vertical, Self.verticalInset)
            .background(hovering ? DS.Palette.hoverFill : .clear, in: .rect(cornerRadius: DS.Radius.row))
            .modifier(OriginalTarget(open: open, hovering: $hovering))
            .padding(.horizontal, -Self.horizontalInset)
            .padding(.vertical, -Self.verticalInset)
    }
}
