import AppKit
import SwiftUI

/// The theme picked in Settings. `system` follows the Mac.
enum ThemeChoice: String, CaseIterable, Identifiable {
    case system, light, dark
    static let key = "theme"
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var detail: String {
        switch self {
        case .system: return "Follows your Mac"
        case .light: return "Always light"
        case .dark: return "Always dark"
        }
    }

    static var saved: ThemeChoice { ThemeChoice(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .system }

    /// Sets it for the whole app: windows, sheets, menus and the Dynamic Island.
    @MainActor func apply() {
        switch self {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

/// Settings (⌘,), as in the "Lynkei light" canvas: the theme, and the Dynamic Island.
struct SettingsView: View {
    @Bindable var island: IslandController
    @AppStorage(ThemeChoice.key) private var theme = ThemeChoice.system
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            section("Theme") {
                HStack(spacing: 16) {
                    ForEach(ThemeChoice.allCases) { c in
                        ThemeCard(choice: c, selected: theme == c) { theme = c; c.apply() }
                    }
                }
                .padding(16)
            }
            section("Dynamic Island") {
                VStack(spacing: 0) {
                    row("Show the island", "Also in the menu bar menu") {
                        PillGroup(items: IslandController.Mode.allCases, title: \.short, selection: $island.mode, height: 22).fixedSize()
                    }
                    Rectangle().fill(Theme.line).frame(height: 1)
                    row("Colours", "The island uses the theme chosen above") {
                        HStack(spacing: 8) {
                            Capsule().fill(Theme.Island.fill).frame(width: 44, height: 14).overlay(Capsule().stroke(Theme.line2))
                            Text(scheme == .dark ? "Dark now" : "Light now").font(.system(size: 12.5)).foregroundStyle(Theme.muted)
                        }
                    }
                }
            }
        }
        .padding(EdgeInsets(top: 22, leading: 26, bottom: 26, trailing: 26))
        .frame(width: 700)
        .background(Theme.bg)
        .foregroundStyle(Theme.fg)
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.system(size: 13, weight: .semibold))
            content()
                .frame(maxWidth: .infinity)
                .background(RoundedRectangle(cornerRadius: 12).fill(Theme.panel).cardShadow())
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line))
        }
    }

    private func row<C: View>(_ title: String, _ detail: String, @ViewBuilder _ control: () -> C) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium))
                Text(detail).font(.system(size: 12)).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 0)
            control()
        }
        .padding(.horizontal, 16).padding(.vertical, 13)
    }
}

/// One theme: a small picture of the window, the name, and a radio button.
private struct ThemeCard: View {
    let choice: ThemeChoice
    let selected: Bool
    let pick: () -> Void

    var body: some View {
        Button(action: pick) {
            VStack(alignment: .leading, spacing: 10) {
                picture
                    .frame(height: 104)
                    .clipShape(RoundedRectangle(cornerRadius: 11))
                    .overlay(RoundedRectangle(cornerRadius: 11).stroke(Theme.line2, lineWidth: selected ? 0 : 1))
                    .overlay(RoundedRectangle(cornerRadius: 14).inset(by: -3.5).stroke(Theme.accent, lineWidth: selected ? 2.5 : 0))
                HStack(alignment: .top, spacing: 8) {
                    Circle().stroke(selected ? Theme.accent : Theme.line2, lineWidth: selected ? 4.5 : 1.5)
                        .frame(width: selected ? 10.5 : 13.5, height: selected ? 10.5 : 13.5)
                        .frame(width: 15, height: 15).padding(.top, 1)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(choice.title).font(.system(size: 13, weight: .semibold))
                        Text(choice.detail).font(.system(size: 12)).foregroundStyle(Theme.muted)
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(choice.title), \(choice.detail)")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder private var picture: some View {
        switch choice {
        case .light: MiniWindow(dark: false)
        case .dark: MiniWindow(dark: true)
        case .system: MiniWindow(dark: false).overlay { MiniWindow(dark: true).clipShape(RightHalf()) }
        }
    }

    private struct RightHalf: Shape {
        func path(in r: CGRect) -> Path {
            Path { p in
                p.move(to: CGPoint(x: r.width * 0.56, y: 0))
                p.addLine(to: CGPoint(x: r.width, y: 0))
                p.addLine(to: CGPoint(x: r.width, y: r.height))
                p.addLine(to: CGPoint(x: r.width * 0.44, y: r.height))
                p.closeSubpath()
            }
        }
    }
}

/// The picture on a theme card. Its colours are fixed: it shows that theme whichever one is on.
private struct MiniWindow: View {
    let dark: Bool

    var body: some View {
        let c = dark
            ? (wall: [0x22314C, 0x40303F], side: 0x1A1D23, panel: 0x13151A, line: 0x33373F, fg: 0xE9EBF0, accent: 0x7C8CFF, sel: 0x33395F)
            : (wall: [0xC6D6EE, 0xEBDDE0], side: 0xF1F3F7, panel: 0xFFFFFF, line: 0xD9DDE5, fg: 0x171A21, accent: 0x4650DB, sel: 0xD5D9FC)
        func col(_ h: Int) -> Color { Color(hex: UInt32(h)) }
        func bar(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: Color, _ r: CGFloat = 2) -> some View {
            RoundedRectangle(cornerRadius: r).fill(color).frame(width: w, height: h).offset(x: x, y: y)
        }
        return LinearGradient(colors: c.wall.map(col), startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    col(c.panel)
                    col(c.side).frame(width: 42)
                    ForEach(Array([0xFF5F57, 0xFEBC2E, 0x28C840].enumerated()), id: \.offset) { i, h in
                        Circle().fill(col(h)).frame(width: 5, height: 5).offset(x: 7 + CGFloat(i) * 8, y: 7)
                    }
                    bar(7, 22, 27, 8, col(c.sel), 3)
                    bar(7, 37, 22, 4, col(c.line))
                    bar(7, 47, 25, 4, col(c.line))
                    bar(53, 13, 52, 6, col(c.fg).opacity(0.8), 3)
                    bar(53, 28, 100, 5, col(c.line), 3)
                    bar(53, 40, 84, 5, col(c.line), 3)
                    bar(53, 54, 38, 14, col(c.accent), 4)
                }
                .clipShape(RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(col(c.line)))
                .padding(EdgeInsets(top: 14, leading: 14, bottom: -10, trailing: -10))
            }
    }
}
