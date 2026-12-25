import AppKit

/// Colors that follow the panel's appearance, with stronger variants for Increase Contrast.
enum Palette {
    static let editor = dynamic(light: 0xFFFFFF, dark: 0x1E1E1E)
    static let sidebar = dynamic(light: 0xF6F6F6, dark: 0x262626)
    static let text = dynamic(light: 0x262626, dark: 0xDADADA, lightContrast: 0x000000, darkContrast: 0xFFFFFF)
    static let muted = dynamic(light: 0x666666, dark: 0xA3A3A3, lightContrast: 0x3A3A3A, darkContrast: 0xD6D6D6)
    static let accent = dynamic(light: 0x6741C5, dark: 0xA88BFA, lightContrast: 0x4A2A9C, darkContrast: 0xC9B6FF)
    static let divider = dynamic(light: 0xE2E2E2, dark: 0x363636, lightContrast: 0x8A8A8A, darkContrast: 0x8A8A8A)
    static let raised = dynamic(light: 0xFFFFFF, dark: 0x2C2C2C)
    static let field = dynamic(light: 0xF6F6F6, dark: 0x1E1E1E)
    static let hover = dynamic(light: 0x000000, dark: 0xFFFFFF, alpha: 0.07)
    static let selection = dynamic(light: 0x6741C5, dark: 0xA88BFA, alpha: 0.2)
    static let warning = dynamic(light: 0x9A4B00, dark: 0xF2B45A)
    static let error = dynamic(light: 0xB3261E, dark: 0xFF8A80)
    static let onAccent = dynamic(light: 0xFFFFFF, dark: 0x1E1E1E)

    private static func dynamic(
        light: Int, dark: Int, lightContrast: Int? = nil, darkContrast: Int? = nil, alpha: CGFloat = 1
    ) -> NSColor {
        NSColor(name: nil) { appearance in
            let names: [NSAppearance.Name] = [
                .aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua,
            ]
            let hex = switch appearance.bestMatch(from: names) {
            case .darkAqua: dark
            case .accessibilityHighContrastAqua: lightContrast ?? light
            case .accessibilityHighContrastDarkAqua: darkContrast ?? dark
            default: light
            }
            return NSColor(
                srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: alpha
            )
        }
    }
}

enum Metrics {
    static let tabStrip: CGFloat = 34
    static let navigation: CGFloat = 30
    static let footer: CGFloat = 26
    static let row: CGFloat = 24
    static let drawerWidth: CGFloat = 220
    static let explorerWidths: ClosedRange<CGFloat> = 180...300
    static let splitBreakpoint: CGFloat = 620
    static let editorMargin: CGFloat = 16
    static let trafficLights: CGFloat = 78
}
