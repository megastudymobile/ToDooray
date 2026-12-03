// Author: JunyoungJung · 2026-12-03
import AppKit
import Briefing
import SwiftUI

/// 항목의 출처 칩: 서비스 로고와 이름(`업무`, `메신저`, `메일`, `Slack`). 테두리는 서비스 색이다.
///
/// 디자인시스템 원칙 3("색은 상태를 말할 때만")의 유일한 예외다. 출처 칩의 색은 상태가 아니라
/// 어느 서비스에서 온 일인지를 알린다.
struct SourceChip: View {
    let source: Source
    /// 처리한 줄에서는 서비스 색을 빼고 로고를 흐리게 한다.
    var faded = false

    var body: some View {
        let service = SourceService(source)
        HStack(spacing: DS.Space.s4) {
            SourceLogo(service: service)
                .opacity(faded ? 0.5 : 1)
            Text(BriefingCopy.sourceName(source))
        }
        .font(DS.Typography.smallStrong)
        .foregroundStyle(faded ? DS.Palette.labelSecondary : DS.Palette.labelPrimary)
        // 디자인시스템 SourceChip: 로고 쪽 2pt, 글자 쪽 5pt.
        .padding(.leading, DS.Space.s2)
        .padding(.trailing, DS.Space.s5)
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.chip)
                .strokeBorder(faded ? DS.Palette.labelSecondary : service.color, lineWidth: DS.Stroke.thin)
        )
        .fixedSize()
    }
}

/// 출처가 속한 서비스. Dooray의 업무·메신저·메일은 같은 로고와 색을 쓰고 이름으로 나눈다.
enum SourceService: Hashable {
    case dooray, slack

    init(_ source: Source) {
        self = source == .slack ? .slack : .dooray
    }

    var color: Color {
        switch self {
        case .dooray: DS.Palette.sourceDooray
        case .slack: DS.Palette.sourceSlack
        }
    }

    /// 로고로 아이콘을 빌려 오는 macOS 앱.
    var appBundleID: String {
        switch self {
        case .dooray: "com.dooray.messenger"
        case .slack: "com.tinyspeck.slackmacgap"
        }
    }

    /// 앱이 설치되지 않았을 때 그리는 SF Symbol.
    var fallbackSymbol: String {
        switch self {
        case .dooray: "bubble.left.fill"
        case .slack: "number"
        }
    }
}

/// 서비스 로고. 설치된 서비스 앱의 아이콘을 쓰고, 앱이 없으면 SF Symbol을 서비스 색으로 그린다.
private struct SourceLogo: View {
    let service: SourceService

    /// 디자인시스템 `td-source-logo`의 12pt.
    private static let size: CGFloat = 12

    var body: some View {
        Group {
            if let icon = AppIconCache.icon(bundleID: service.appBundleID) {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
            } else {
                Image(systemName: service.fallbackSymbol)
                    .font(DS.Typography.glyphSmall)
                    .foregroundStyle(service.color)
            }
        }
        .frame(width: Self.size, height: Self.size)
        .accessibilityHidden(true)
    }
}

/// 다른 앱의 아이콘. 처음 그릴 때 한 번 찾고 기억한다. 앱이 없으면 nil을 기억한다.
@MainActor
private enum AppIconCache {
    private static var icons: [String: NSImage?] = [:]

    static func icon(bundleID: String) -> NSImage? {
        if let cached = icons[bundleID] { return cached }
        let icon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).flatMap { iconFile(appURL: $0) }
        icons[bundleID] = icon
        return icon
    }

    /// 앱 번들의 아이콘 파일(`CFBundleIconFile`)을 읽는다.
    ///
    /// `NSWorkspace.icon(forFile:)`은 macOS 규격에 맞지 않는 아이콘을 회색 타일 안에 줄여 넣어 돌려준다.
    /// 12pt 칩에서는 로고가 알아보기 어려울 만큼 작아지므로 원래 그림을 쓴다.
    private static func iconFile(appURL: URL) -> NSImage? {
        guard let bundle = Bundle(url: appURL),
              let name = bundle.object(forInfoDictionaryKey: "CFBundleIconFile") as? String,
              let url = bundle.url(forResource: name, withExtension: name.hasSuffix(".icns") ? nil : "icns"),
              let image = NSImage(contentsOf: url)
        else { return nil }
        return trimmingTransparentMargin(image)
    }

    /// 그림 둘레의 투명한 여백을 잘라 로고가 칩을 채우게 한다.
    private static func trimmingTransparentMargin(_ image: NSImage) -> NSImage {
        var rect = CGRect(x: 0, y: 0, width: 128, height: 128)
        guard let cgImage = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return image }
        let width = cgImage.width
        let height = cgImage.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return image }

        // 버퍼의 첫 줄이 그림의 맨 위 줄이다. cropping(to:)도 왼쪽 위를 원점으로 쓴다.
        var left = width, top = height, right = -1, bottom = -1
        for y in 0..<height {
            for x in 0..<width where pixels[(y * width + x) * 4 + 3] > 20 {
                left = min(left, x)
                right = max(right, x)
                top = min(top, y)
                bottom = max(bottom, y)
            }
        }
        guard right >= left,
              let cropped = cgImage.cropping(to: CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1))
        else { return image }
        return NSImage(cgImage: cropped, size: .zero)
    }
}
