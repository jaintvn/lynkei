import AppKit
import SwiftUI

/// Tokens from the Claude Design canvases "Lynkei UI" (dark, "Graphite + Electric Indigo") and
/// "Lynkei light". The light theme is its own palette, not the dark one inverted: surfaces step
/// from grey to white, and each status has a dark ink for text, a brighter fill for dots and bars,
/// and a pale tint behind it. Every colour follows the appearance chosen in Settings.
enum Theme {
    // Surfaces
    /// The page behind cards.
    static let bg = dyn(dark: (0x0D0E11, 1), light: (0xF3F4F8, 1))
    /// The page behind a list or an editor that is not made of cards.
    static let canvas = dyn(dark: (0x0D0E11, 1), light: (0xFFFFFF, 1))
    static let panel = dyn(dark: (0x13151A, 1), light: (0xFFFFFF, 1))
    static let header = dyn(dark: (0x13151A, 1), light: (0xF6F7F9, 1))
    static let sidebar = dyn(dark: (0x13151A, 1), light: (0xF1F3F7, 1))
    static let inspector = dyn(dark: (0x13151A, 1), light: (0xF8F9FB, 1))
    /// The body of a sheet that holds cards.
    static let sheet = dyn(dark: (0x13151A, 1), light: (0xF3F4F8, 1))
    /// Fields, buttons and cards that sit on a panel.
    static let raised = dyn(dark: (0x1A1D23, 1), light: (0xFFFFFF, 1))
    /// Outlined buttons: no fill in dark, white in light.
    static let button = dyn(dark: (0, 0), light: (0xFFFFFF, 1))
    /// The tray of a switcher, and its selected pill.
    static let tray = dyn(dark: (0x1A1D23, 1), light: (0xE6E9EF, 1))
    static let pill = dyn(dark: (0x13151A, 1), light: (0xFFFFFF, 1))
    static let track = dyn(dark: (0xFFFFFF, 0.07), light: (0xE6E9EF, 1))
    /// The square behind a device icon.
    static let tile = dyn(dark: (0x13151A, 1), light: (0xF1F3F7, 1))
    static let tableHead = dyn(dark: (0x0D0E11, 1), light: (0xFAFBFC, 1))
    static let cardHead = dyn(dark: (0, 0), light: (0xFAFBFC, 1))
    static let footer = dyn(dark: (0x13151A, 1), light: (0xFAFBFC, 1))
    static let groupRow = dyn(dark: (0x1A1D23, 0.5), light: (0xFAFBFC, 1))
    static let failedRow = dyn(dark: (0xFF6B70, 0.05), light: (0xFFF6F6, 1))
    static let hoverRow = dyn(dark: (0x7C8CFF, 0.08), light: (0xF5F6FA, 1))

    // Lines and shadows
    static let line = dyn(dark: (0xFFFFFF, 0.07), light: (0xE3E6EC, 1))
    static let rowLine = dyn(dark: (0xFFFFFF, 0.07), light: (0xEEF0F4, 1))
    static let line2 = dyn(dark: (0xFFFFFF, 0.12), light: (0xCBD0DA, 1))
    /// Edges that only light needs, where white sits on near-white.
    static let lightLine = dyn(dark: (0, 0), light: (0xE3E6EC, 1))
    static let trayLine = dyn(dark: (0xFFFFFF, 0.07), light: (0, 0))
    static let fieldLine = dyn(dark: (0xFFFFFF, 0.07), light: (0xCBD0DA, 1))
    static let shadow = dyn(dark: (0, 0), light: (0x171A21, 0.05))
    static let lift = dyn(dark: (0, 0), light: (0x171A21, 0.16))

    // Text
    static let fg = dyn(dark: (0xE9EBF0, 1), light: (0x171A21, 1))
    static let muted = dyn(dark: (0xA1A7B4, 1), light: (0x4A5261, 1))
    static let faint = dyn(dark: (0x8A91A0, 1), light: (0x606877, 1))

    // Accent
    static let accent = dyn(dark: (0x7C8CFF, 1), light: (0x4650DB, 1))
    static let accentPressed = dyn(dark: (0x7C8CFF, 0.8), light: (0x3640C2, 1))
    static let onAccent = dyn(dark: (0x0D0E11, 1), light: (0xFFFFFF, 1))
    /// Indigo text: links, POST, "Edited".
    static let link = dyn(dark: (0x7C8CFF, 1), light: (0x3640C2, 1))
    static let selection = dyn(dark: (0x7C8CFF, 0.16), light: (0xE8EAFE, 1))
    static let selectionLine = dyn(dark: (0x7C8CFF, 0.55), light: (0xB9BFF7, 1))
    /// Text on a selected chip or tab.
    static let selectedText = dyn(dark: (0xE9EBF0, 1), light: (0x3640C2, 1))
    static let focusRing = dyn(dark: (0, 0), light: (0x4650DB, 0.16))
    static let invalidRing = dyn(dark: (0, 0), light: (0xE5484D, 0.14))
    static let off = dyn(dark: (0xFFFFFF, 0.12), light: (0x858D9B, 1))
    static let idleDot = dyn(dark: (0xFFFFFF, 0.12), light: (0xA9B0BC, 1))
    static let disabled = dyn(dark: (0x7C8CFF, 0.5), light: (0xE6E9EF, 1))
    static let onDisabled = dyn(dark: (0x0D0E11, 0.8), light: (0x606877, 1))
    /// macOS switches and default buttons: the Mac's own accent in dark, indigo in light.
    static let control = Color(nsColor: NSColor(name: nil) { a in
        isDark(a) ? .controlAccentColor : NSColor(srgbRed: 0x46 / 255, green: 0x50 / 255, blue: 0xDB / 255, alpha: 1)
    })

    // Status inks. `Color.solid`, `.tint`, `.wash` and `.edge` give the colours that go with each.
    static let s2xx = dyn(dark: (0x3DD68C, 1), light: (0x0B6B45, 1))
    static let s3xx = dyn(dark: (0x9AACC6, 1), light: (0x44546C, 1))
    static let s4xx = dyn(dark: (0xF5B544, 1), light: (0x8A5000, 1))
    static let s5xx = dyn(dark: (0xFF6B70, 1), light: (0xB81D28, 1))
    static let failed = dyn(dark: (0xE879F0, 1), light: (0x8B2497, 1))
    static let paused = dyn(dark: (0xFF9F43, 1), light: (0xA84300, 1))
    static let warnText = dyn(dark: (0xE9EBF0, 1), light: (0x5C3600, 1))

    /// One status colour and the shades that belong to it.
    struct Tone {
        let ink, solid, tint, wash, edge: Color
        init(_ ink: Color, dark: UInt32, fill: UInt32, tint: UInt32, edge: UInt32) {
            self.ink = ink
            solid = Theme.dyn(dark: (dark, 1), light: (fill, 1))
            self.tint = Theme.dyn(dark: (dark, 0.15), light: (tint, 1))
            wash = Theme.dyn(dark: (dark, 0.10), light: (tint, 1))
            self.edge = Theme.dyn(dark: (dark, 0.30), light: (edge, 1))
        }
    }
    private static let tones: [Color: Tone] = {
        let all = [
            Tone(s2xx, dark: 0x3DD68C, fill: 0x159A64, tint: 0xDFF5E9, edge: 0xA9DFC4),
            Tone(s3xx, dark: 0x9AACC6, fill: 0x7185A3, tint: 0xE9EDF3, edge: 0xCBD0DA),
            Tone(s4xx, dark: 0xF5B544, fill: 0xC67600, tint: 0xFFF0D2, edge: 0xF1D59C),
            Tone(s5xx, dark: 0xFF6B70, fill: 0xE5484D, tint: 0xFDE6E7, edge: 0xE9B4B8),
            Tone(failed, dark: 0xE879F0, fill: 0xB84CC4, tint: 0xF7E7FA, edge: 0xE3BDE8),
            Tone(paused, dark: 0xFF9F43, fill: 0xE2660A, tint: 0xFFEBDB, edge: 0xF0B48A),
            Tone(accent, dark: 0x7C8CFF, fill: 0x4650DB, tint: 0xE8EAFE, edge: 0xB9BFF7),
            Tone(link, dark: 0x7C8CFF, fill: 0x4650DB, tint: 0xE8EAFE, edge: 0xB9BFF7),
        ]
        return Dictionary(uniqueKeysWithValues: all.map { ($0.ink, $0) })
    }()
    static func tone(_ c: Color) -> Tone? { tones[c] }

    // A held call
    static let heldBanner = dyn(dark: (0x28211E, 1), light: (0xFFEBDB, 1))
    static let heldBannerLine = dyn(dark: (0xFFFFFF, 0.07), light: (0xF3CDB2, 1))
    static let heldPill = dyn(dark: (0xFF9F43, 0.16), light: (0xA84300, 1))
    static let onHeldPill = dyn(dark: (0xFF9F43, 1), light: (0xFFFFFF, 1))
    static let heldItem = dyn(dark: (0x7C8CFF, 0.16), light: (0xFFEBDB, 1))
    static let heldItemLine = dyn(dark: (0, 0), light: (0xF0B48A, 1))

    // JSON
    static let key = dyn(dark: (0x9CB4FF, 1), light: (0x3640C2, 1))
    static let str = dyn(dark: (0x7EE2B8, 1), light: (0x0B6B45, 1))
    static let num = dyn(dark: (0xF5B544, 1), light: (0xA84300, 1))
    static let bool = dyn(dark: (0xF5B544, 1), light: (0x8B2497, 1))
    static let null = dyn(dark: (0xF5B544, 1), light: (0x606877, 1))
    static let treeKey = dyn(dark: (0xE9EBF0, 1), light: (0x3640C2, 1))
    static let treeNum = dyn(dark: (0x7C8CFF, 1), light: (0xA84300, 1))
    static let treeBool = dyn(dark: (0xFF9F43, 1), light: (0x8B2497, 1))
    /// Search matches, and the current one.
    static let match = dyn(dark: (0xFFD60A, 0.3), light: (0xFFE48A, 1))
    static let currentMatch = dyn(dark: (0xFF9F0A, 0.75), light: (0xFFB224, 1))

    static let android = dyn(dark: (0x3DDC84, 1), light: (0x1E8E4E, 1))

    /// The Dynamic Island: black glass in dark, white in light.
    enum Island {
        static let fill = dyn(dark: (0x000000, 1), light: (0xFDFDFE, 1))
        static let line = dyn(dark: (0, 0), light: (0x171A21, 0.12))
        static let heldLine = dyn(dark: (0xFF9F43, 0.45), light: (0xE2660A, 1))
        static let text = dyn(dark: (0xFFFFFF, 1), light: (0x171A21, 1))
        static let muted = dyn(dark: (0xFFFFFF, 0.62), light: (0x4A5261, 1))
        static let chip = dyn(dark: (0xFFFFFF, 0.10), light: (0xEEF0F5, 1))
        static let tabOn = dyn(dark: (0xFFFFFF, 0.10), light: (0xE8EAFE, 1))
        static let tabOnLine = dyn(dark: (0xFFFFFF, 0.18), light: (0xB9BFF7, 1))
        static let tabLine = dyn(dark: (0xFFFFFF, 0.08), light: (0xE3E6EC, 1))
        static let toggleOn = dyn(dark: (0xFFFFFF, 0.12), light: (0xFFFFFF, 1))
        static let toggleOnLine = dyn(dark: (0, 0), light: (0xCBD0DA, 1))
        static let toggleOff = dyn(dark: (0xFFFFFF, 0.04), light: (0xEEF0F5, 1))
        static let offDot = dyn(dark: (0xFFFFFF, 0.25), light: (0x858D9B, 1))
        static let failed = dyn(dark: (0xFF6B70, 1), light: (0x8B2497, 1))
        static let badge = dyn(dark: (0xFF6B70, 1), light: (0xB81D28, 1))
        static let onBadge = dyn(dark: (0x0D0E11, 1), light: (0xFFFFFF, 1))
        static let abort = dyn(dark: (0xFF8A8E, 1), light: (0xB81D28, 1))
    }

    static let mono = Font.system(size: 12, design: .monospaced)
    static let monoSmall = Font.system(size: 11, weight: .semibold, design: .monospaced)

    /// A soft glow around a live dot. Light has none.
    static func glow(_ hex: UInt32, _ alpha: Double) -> Color { dyn(dark: (hex, alpha), light: (0, 0)) }

    private static func isDark(_ a: NSAppearance) -> Bool { a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }

    fileprivate static func dyn(dark: (UInt32, Double), light: (UInt32, Double)) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let (hex, alpha) = isDark(appearance) ? dark : light
            return NSColor(
                srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: alpha)
        })
    }
}

extension Color {
    /// For dots, bars and lines: brighter than the ink, which light keeps dark enough to read.
    var solid: Color { Theme.tone(self)?.solid ?? self }
    /// Behind a status label.
    var tint: Color { Theme.tone(self)?.tint ?? opacity(0.14) }
    /// Behind a whole notice, with `edge` around it.
    var wash: Color { Theme.tone(self)?.wash ?? opacity(0.10) }
    var edge: Color { Theme.tone(self)?.edge ?? opacity(0.30) }
}

extension View {
    /// The small shadow under cards and buttons. Only light has one.
    func cardShadow() -> some View { shadow(color: Theme.shadow, radius: 1, y: 1) }

    /// The face of an outlined button.
    func buttonFace(_ radius: CGFloat = 8) -> some View {
        background(RoundedRectangle(cornerRadius: radius).fill(Theme.button).cardShadow())
            .overlay(RoundedRectangle(cornerRadius: radius).stroke(Theme.line2))
    }

    /// A box for code, headers or a body. Light needs an edge, where white sits on near-white.
    func well(_ radius: CGFloat) -> some View {
        background(RoundedRectangle(cornerRadius: radius).fill(Theme.raised))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(Theme.lightLine))
    }

    /// The soft ring outside a field that has the focus or holds a mistake.
    func ring(_ color: Color, radius: CGFloat, on: Bool) -> some View {
        overlay(RoundedRectangle(cornerRadius: radius + 1.5).inset(by: -2).stroke(on ? color : .clear, lineWidth: 3).allowsHitTesting(false))
    }
}

/// The indigo bar at the left of a selected row.
struct SelectionBar: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View { Rectangle().fill(Theme.accent).frame(width: scheme == .dark ? 2 : 3) }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}
