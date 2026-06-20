import AppKit
import SwiftUI

enum TranslationTheme {
    static let radius: CGFloat = 8
    static let smallRadius: CGFloat = 6
    static let glassRadius: CGFloat = 30
    static let glassControlRadius: CGFloat = 17

    static let tint = adaptiveColor(
        light: NSColor(calibratedRed: 0.16, green: 0.52, blue: 0.45, alpha: 1),
        dark: NSColor(calibratedRed: 0.45, green: 0.82, blue: 0.74, alpha: 1)
    )
    static let onTint = adaptiveColor(
        light: NSColor.white,
        dark: NSColor(calibratedWhite: 0.08, alpha: 1)
    )
    static let coral = adaptiveColor(
        light: NSColor(calibratedRed: 0.86, green: 0.32, blue: 0.33, alpha: 1),
        dark: NSColor(calibratedRed: 1.00, green: 0.52, blue: 0.54, alpha: 1)
    )
    static let amber = adaptiveColor(
        light: NSColor(calibratedRed: 0.78, green: 0.48, blue: 0.12, alpha: 1),
        dark: NSColor(calibratedRed: 1.00, green: 0.70, blue: 0.28, alpha: 1)
    )
    static let sky = adaptiveColor(
        light: NSColor(calibratedRed: 0.20, green: 0.48, blue: 0.74, alpha: 1),
        dark: NSColor(calibratedRed: 0.48, green: 0.74, blue: 1.00, alpha: 1)
    )
    static let plum = adaptiveColor(
        light: NSColor(calibratedRed: 0.52, green: 0.36, blue: 0.73, alpha: 1),
        dark: NSColor(calibratedRed: 0.74, green: 0.62, blue: 0.96, alpha: 1)
    )
    static let leaf = adaptiveColor(
        light: NSColor(calibratedRed: 0.30, green: 0.56, blue: 0.23, alpha: 1),
        dark: NSColor(calibratedRed: 0.56, green: 0.84, blue: 0.46, alpha: 1)
    )

    static let surface = adaptiveColor(
        light: NSColor(calibratedRed: 0.97, green: 0.98, blue: 0.97, alpha: 1),
        dark: NSColor(calibratedRed: 0.13, green: 0.14, blue: 0.15, alpha: 1)
    )
    static let elevatedSurface = adaptiveColor(
        light: NSColor(calibratedRed: 1.00, green: 1.00, blue: 0.99, alpha: 1),
        dark: NSColor(calibratedRed: 0.17, green: 0.18, blue: 0.19, alpha: 1)
    )
    static let recessedSurface = adaptiveColor(
        light: NSColor(calibratedRed: 0.92, green: 0.95, blue: 0.94, alpha: 1),
        dark: NSColor(calibratedRed: 0.10, green: 0.11, blue: 0.12, alpha: 1)
    )
    static let border = adaptiveColor(
        light: NSColor(calibratedWhite: 0.0, alpha: 0.10),
        dark: NSColor(calibratedWhite: 1.0, alpha: 0.14)
    )
    static let subtleBorder = adaptiveColor(
        light: NSColor(calibratedWhite: 0.0, alpha: 0.07),
        dark: NSColor(calibratedWhite: 1.0, alpha: 0.09)
    )
    static let softShadow = adaptiveColor(
        light: NSColor(calibratedRed: 0.22, green: 0.28, blue: 0.36, alpha: 0.16),
        dark: NSColor(calibratedWhite: 0.0, alpha: 0.45)
    )
    static let glassHairline = adaptiveColor(
        light: NSColor(calibratedWhite: 1.0, alpha: 0.86),
        dark: NSColor(calibratedWhite: 1.0, alpha: 0.12)
    )
    static let glassWhitewash = adaptiveColor(
        light: NSColor(calibratedWhite: 1.0, alpha: 0.82),
        dark: NSColor(calibratedWhite: 0.16, alpha: 0.72)
    )
    static let glassPanelFill = adaptiveColor(
        light: NSColor(calibratedRed: 0.985, green: 0.988, blue: 0.98, alpha: 0.74),
        dark: NSColor(calibratedRed: 0.17, green: 0.18, blue: 0.19, alpha: 0.82)
    )
    static let glassToolbarFill = adaptiveColor(
        light: NSColor(calibratedWhite: 1.0, alpha: 0.72),
        dark: NSColor(calibratedWhite: 0.18, alpha: 0.80)
    )
    static let glassFieldFill = adaptiveColor(
        light: NSColor(calibratedWhite: 1.0, alpha: 0.66),
        dark: NSColor(calibratedWhite: 0.10, alpha: 0.58)
    )
    static let glassHighlightStart = adaptiveColor(
        light: NSColor(calibratedWhite: 1.0, alpha: 0.48),
        dark: NSColor(calibratedWhite: 1.0, alpha: 0.08)
    )
    static let glassHighlightEnd = adaptiveColor(
        light: NSColor(calibratedWhite: 1.0, alpha: 0.18),
        dark: NSColor(calibratedWhite: 1.0, alpha: 0.03)
    )
    static let liquidBase = adaptiveColor(
        light: NSColor(calibratedRed: 0.918, green: 0.941, blue: 0.953, alpha: 1),
        dark: NSColor(calibratedRed: 0.078, green: 0.089, blue: 0.102, alpha: 1)
    )
    static let liquidSkyGlow = adaptiveColor(
        light: NSColor(calibratedRed: 0.812, green: 0.878, blue: 1.0, alpha: 0.42),
        dark: NSColor(calibratedRed: 0.22, green: 0.40, blue: 0.62, alpha: 0.28)
    )
    static let liquidWarmGlow = adaptiveColor(
        light: NSColor(calibratedRed: 0.976, green: 0.898, blue: 0.776, alpha: 0.38),
        dark: NSColor(calibratedRed: 0.46, green: 0.26, blue: 0.17, alpha: 0.22)
    )
    static let liquidLeafGlow = adaptiveColor(
        light: NSColor(calibratedRed: 0.847, green: 0.941, blue: 0.886, alpha: 0.46),
        dark: NSColor(calibratedRed: 0.16, green: 0.34, blue: 0.28, alpha: 0.26)
    )
    static let liquidWash = adaptiveColor(
        light: NSColor(calibratedWhite: 1.0, alpha: 0.60),
        dark: NSColor(calibratedWhite: 0.0, alpha: 0.18)
    )

    static func actionAccent(index: Int) -> Color {
        let colors = [tint, sky, coral, amber, plum, leaf]
        return colors[((index % colors.count) + colors.count) % colors.count]
    }

    static func actionFill(_ accent: Color) -> Color {
        accent.opacity(0.16)
    }

    private static func adaptiveColor(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.darkAqua, .aqua])
            return match == .darkAqua ? dark : light
        })
    }

    static func appKitGlassPanelFill(for appearance: NSAppearance) -> NSColor {
        let match = appearance.bestMatch(from: [.darkAqua, .aqua])
        if match == .darkAqua {
            return NSColor(calibratedRed: 0.17, green: 0.18, blue: 0.19, alpha: 0.82)
        }
        return NSColor(calibratedRed: 0.985, green: 0.988, blue: 0.98, alpha: 0.74)
    }

    static func appKitGlassHairline(for appearance: NSAppearance) -> NSColor {
        let match = appearance.bestMatch(from: [.darkAqua, .aqua])
        if match == .darkAqua {
            return NSColor(calibratedWhite: 1.0, alpha: 0.12)
        }
        return NSColor(calibratedWhite: 1.0, alpha: 0.86)
    }
}

enum TranslationGlassButtonTone: Equatable {
    case neutral
    case primary
    case danger
    case amber

    var fill: Color {
        switch self {
        case .neutral:
            return TranslationTheme.glassWhitewash
        case .primary:
            return TranslationTheme.tint.opacity(0.92)
        case .danger:
            return TranslationTheme.coral.opacity(0.92)
        case .amber:
            return TranslationTheme.amber.opacity(0.92)
        }
    }

    var foreground: Color {
        switch self {
        case .neutral:
            return .primary
        case .primary, .danger, .amber:
            return TranslationTheme.onTint
        }
    }
}

struct TranslationGlassButtonStyle: ButtonStyle {
    var tone: TranslationGlassButtonTone = .neutral
    var minWidth: CGFloat = 76
    var height: CGFloat = 34

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: tone == .neutral ? .medium : .semibold))
            .foregroundStyle(tone.foreground)
            .lineLimit(1)
            .padding(.horizontal, 14)
            .frame(minWidth: minWidth, minHeight: height)
            .contentShape(Capsule(style: .continuous))
            .background(
                Capsule(style: .continuous)
                    .fill(tone.fill)
                    .shadow(color: TranslationTheme.softShadow.opacity(tone == .neutral ? 0.45 : 0.6), radius: 12, x: 0, y: 7)
            )
            .overlay(
                Capsule(style: .continuous)
                    .stroke(TranslationTheme.glassHairline, lineWidth: 1)
            )
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.88 : 1)
    }
}

struct TranslationLiquidWindowBackground: View {
    var body: some View {
        ZStack {
            TranslationTheme.liquidBase
            LinearGradient(
                colors: [
                    TranslationTheme.liquidSkyGlow,
                    Color.clear
                ],
                startPoint: .topLeading,
                endPoint: .center
            )
            LinearGradient(
                colors: [
                    TranslationTheme.liquidWarmGlow,
                    Color.clear
                ],
                startPoint: .topTrailing,
                endPoint: .center
            )
            LinearGradient(
                colors: [
                    Color.clear,
                    TranslationTheme.liquidLeafGlow
                ],
                startPoint: .center,
                endPoint: .bottom
            )
            TranslationTheme.liquidWash
        }
        .ignoresSafeArea()
    }
}
