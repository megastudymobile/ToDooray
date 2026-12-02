import CoreGraphics
import Foundation

/// Picks how much of the menu bar title to show: full text, the count, or the icon alone.
///
/// macOS silently hides a status item that does not fit, and a hidden item cannot be clicked.
/// There is no API for the room left, so the only signal is trial: show a form, then observe
/// whether the item survived. The ladder remembers what failed so the title does not flicker
/// back every minute.
///
/// 브리핑 표시("• 새 요청 2")가 붙은 제목은 단계가 하나 더 있다. 전체 제목이 숨겨지면 먼저
/// 브리핑 표시만 점 하나로 줄인 `dot`을 보이고, 그것도 숨겨지면 `compact`로 내려간다.
struct TitleLadder: Equatable {
    enum Form: String, Equatable {
        case full, dot, compact, iconOnly
    }

    /// The narrowest full title that was observed hidden. A title that wide is never shown
    /// in full again, so each new failure is narrower than the last.
    private var hiddenFullWidth: CGFloat?
    /// 숨겨진 것을 본 가장 좁은 `dot` 제목의 폭. 전체 제목과 같은 규칙이다.
    private var hiddenDotWidth: CGFloat?
    private var compactWasHidden = false
    private var fullWidth: CGFloat = 0
    /// `dot` 제목의 폭. 줄일 브리핑 표시가 없으면 nil이고, 그때는 이 단계를 건너뛴다.
    private var dotWidth: CGFloat?

    var form: Form {
        guard let hiddenFullWidth, fullWidth >= hiddenFullWidth else { return .full }
        if let dotWidth, hiddenDotWidth.map({ dotWidth < $0 }) ?? true {
            return .dot
        }
        return compactWasHidden ? .iconOnly : .compact
    }

    mutating func titleChanged(fullWidth: CGFloat, dotWidth: CGFloat? = nil) {
        self.fullWidth = fullWidth
        self.dotWidth = dotWidth
    }

    /// The item was found off screen while showing `form`.
    mutating func itemWasHidden() {
        switch form {
        case .full: hiddenFullWidth = fullWidth
        case .dot: hiddenDotWidth = dotWidth
        case .compact: compactWasHidden = true
        case .iconOnly: break
        }
    }

    /// The menu bar may have more room now, so every form gets a new chance.
    mutating func environmentChanged() {
        hiddenFullWidth = nil
        hiddenDotWidth = nil
        compactWasHidden = false
    }
}
