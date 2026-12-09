// Author: JunyoungJung · 2026-12-09
import AppKit
import SwiftUI

/// 누르면 원문을 여는 글. 할 일 카드 제목, 처리한 일 줄, 대화 요약의 장소 이름에 쓴다(디자인시스템 TodoCard·HandledLine·DigestCard).
/// 마우스를 올리면 밑줄과 손가락 커서를 보이고, 도움말은 '원문 열기'다.
struct OriginalLink: View {
    let text: String
    let font: Font
    let open: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            Text(text)
                .font(font)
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
            // 마우스를 올린 채 글이 사라지면 밀어 넣은 커서를 되돌린다.
            if hovering { NSCursor.pop() }
        }
    }
}
