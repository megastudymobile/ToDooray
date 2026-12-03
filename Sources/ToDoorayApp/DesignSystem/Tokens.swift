// Author: JunyoungJung · 2026-12-03
import AppKit
import SwiftUI

/// ToDooray 디자인시스템 토큰. 이름은 디자인시스템 `tokens.json`의 이름을 camelCase로 옮겼다
/// (`bubble-bg` → `DS.Palette.bubbleBg`).
///
/// 디자인시스템의 hex 값은 다크 스크린샷 실측값이다. 앱의 원본은 macOS 의미 색과 투명도이므로
/// 여기서도 의미 색으로 적는다. 라이트·다크는 시스템을 따른다.
/// 설정 창 색(`settings-bg`, `form-*`, `titlebar-*`)만은 와이어프레임 값을 그대로 쓴다. 지금 macOS의
/// 기본 색은 와이어프레임과 다르기 때문이다.
/// 와이어프레임 전용 토큰(`doc-*`)과 시스템 컨트롤이 직접 그리는 색(`control-*`, `menubar-*`,
/// `notification-bg`)은 앱이 그리지 않으므로 두지 않는다.
enum DS {
    enum Palette {
        // 글자
        static let labelPrimary = Color.primary
        static let labelSecondary = Color.secondary
        /// 장식용. 대비 4.5:1에 못 미치므로 읽어야 하는 글에는 쓰지 않는다.
        /// `tertiaryLabelColor`보다 진하게 그려지는 계층 스타일이 앱의 원래 값이다.
        static let labelTertiary = HierarchicalShapeStyle.tertiary
        static let link = Color(nsColor: .linkColor)
        static let divider = SeparatorShapeStyle()

        // 강조·경고
        static let accent = Color.accentColor
        /// 강조색 위의 글자와 체크 표시.
        static let onAccent = Color.white
        static let danger = Color.red

        // 패널 업무 막대
        static let barOverdue = danger
        static let barToday = Color.blue
        static let barUpcoming = Color.orange
        static let barNone = Color.gray

        // 창과 패널
        static let windowBg = Color(nsColor: .windowBackgroundColor)

        // 설정 창(와이어프레임 03~05)
        /// 설정 창 바탕(grouped Form 뒤).
        static let settingsBg = Color(nsColor: AppKitPalette.settingsBg)
        /// 설정 Form 구획 상자, 요일별 시간 미리보기 상자.
        static let formSection = Color(light: 0xf7f7f7, dark: 0x2c2d2c)
        /// 창 제목 줄 아래 경계.
        static let titlebarLine = Color(light: 0xcfcfcf, dark: 0x1a1a1a)
        static let panelCard = Color(nsColor: .controlBackgroundColor).opacity(0.72)
        /// 포인터를 올린 브리핑 줄. 디자인시스템에는 없는 상태다.
        static let panelCardHover = Color(nsColor: .controlBackgroundColor).opacity(0.9)
        static let hoverFill = Color.primary.opacity(0.07)
        static let problemDash = Color.primary.opacity(0.7)
        static let appIcon = Color(red: 0.91, green: 0.42, blue: 0.36)
        static let panelShadow = Color.black.opacity(0.18)

        // 브리핑
        static let bubbleBg = Color.primary.opacity(0.05)
        static let bubbleBorder = Color.primary.opacity(0.14)
        static let cardBg = Color(nsColor: .textBackgroundColor)
        static let cardBorder = Color.primary.opacity(0.28)
        static let cardOverdueBorder = danger.opacity(0.7)
        static let doneFill = Color.primary.opacity(0.03)
        static let barDueCard = labelPrimary
        static let barNoneCard = Color.secondary.opacity(0.4)
        static let noteLine = Color.primary.opacity(0.15)
        static let noteLineAccent = accent.opacity(0.6)

        // 출처 칩. 상태가 아니라 서비스를 알리는 색으로, 디자인시스템 원칙 3의 유일한 예외다.
        // 다크 값은 브랜드 색에 흰색을 섞어 카드 바탕 대비 4:1 이상으로 밝혔다.
        /// Dooray(업무·메신저·메일). Dooray Messenger 앱 아이콘 색.
        static let sourceDooray = Color(light: 0x4757c4, dark: 0x7e89d6)
        /// Slack 가지색.
        static let sourceSlack = Color(light: 0x4a154b, dark: 0xa48aa5)
    }

    /// 글자 스타일. 크기와 굵기는 디자인시스템 표와 같다.
    enum Typography {
        static let count = Font.system(size: 28, weight: .bold, design: .rounded)
        static let titleLarge = Font.system(size: 18, weight: .semibold)
        static let title = Font.system(size: 15, weight: .semibold)
        static let headline = Font.system(size: 14, weight: .semibold)
        static let body = Font.system(size: 13)
        static let bodyStrong = Font.system(size: 13, weight: .semibold)
        static let callout = Font.system(size: 12.5)
        static let caption = Font.system(size: 12)
        static let captionStrong = Font.system(size: 12, weight: .semibold)
        static let small = Font.system(size: 11)
        static let smallStrong = Font.system(size: 11, weight: .semibold)
        static let controlSmall = Font.system(size: 11.5, weight: .semibold)
        static let code = Font.system(size: 12).monospaced()
        /// 접기 화살표 같은 작은 기호.
        static let glyphSmall = Font.system(size: 10, weight: .bold)
    }

    /// 간격(`space-*`).
    enum Space {
        static let s1: CGFloat = 1
        static let s2: CGFloat = 2
        static let s4: CGFloat = 4
        static let s5: CGFloat = 5
        static let s6: CGFloat = 6
        static let s8: CGFloat = 8
        static let s10: CGFloat = 10
        static let s12: CGFloat = 12
        static let s14: CGFloat = 14
        static let s16: CGFloat = 16
        static let s18: CGFloat = 18
        static let s20: CGFloat = 20
        static let s32: CGFloat = 32
    }

    /// 모서리(`radius-*`). 크기가 클수록 둥글다.
    enum Radius {
        static let bar: CGFloat = 2
        static let chip: CGFloat = 4
        static let control: CGFloat = 6
        static let row: CGFloat = 8
        static let card: CGFloat = 10
        static let icon: CGFloat = 11
        static let window: CGFloat = 12
        static let bubble: CGFloat = 14
        static let notification: CGFloat = 16
        static let brief: CGFloat = 18
        static let panelCard: CGFloat = 22
        static let panel: CGFloat = 30
    }

    /// 선 굵기(`stroke-*`).
    enum Stroke {
        /// 기본 테두리.
        static let thin: CGFloat = 1
        /// 점선 테두리(브리핑 줄, 메일 비밀번호 칸).
        static let dash: CGFloat = 1.5
    }

    /// 점선은 '아직 끝나지 않음'이다(디자인시스템 원칙 4). 쓰는 곳의 크기에 따라 간격이 다르다.
    enum Dash {
        /// 패널 브리핑 줄(선 1.5).
        static let row: [CGFloat] = [5, 3]
        /// 할 일 카드, 메모리 상자, 메일 계정 칸.
        static let card: [CGFloat] = [4, 3]
        /// 칩과 배지(선 1).
        static let chip: [CGFloat] = [3, 2]
        /// 기한 지난 할 일 카드 막대(선 4).
        static let bar: [CGFloat] = [5, 3]
    }

    /// 창(NSWindow)처럼 AppKit이 직접 받는 색. SwiftUI 색은 `Palette`가 이 값을 감싼다.
    enum AppKitPalette {
        /// 설정 창 바탕(`settings-bg`).
        static let settingsBg = NSColor(light: 0xe9e9e9, dark: 0x252625)
        /// 설정 창 제목 줄(`titlebar-bg`).
        static let titlebarBg = NSColor(light: 0xe3e3e3, dark: 0x2d2e2c)
    }
}

extension NSColor {
    /// 라이트·다크에서 다른 hex 색. 창의 모양(appearance)이 바뀌면 다시 고른다.
    convenience init(light: UInt32, dark: UInt32) {
        self.init(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light)
        }
    }

    /// 0xRRGGBB 형식의 sRGB 색.
    convenience init(hex: UInt32) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xff) / 255,
            green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255,
            alpha: 1
        )
    }
}

extension Color {
    /// 라이트·다크에서 다른 hex 색.
    init(light: UInt32, dark: UInt32) {
        self.init(nsColor: NSColor(light: light, dark: dark))
    }
}
