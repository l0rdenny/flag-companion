import SwiftUI

struct Palette {
    let base, surface, edge, text, secondary, accent: UInt32
    let terminal, cursor, selection: UInt32
    let ansi: [UInt32]
}

extension NSColor {
    convenience init(rgb: UInt32) {
        self.init(
            srgbRed: CGFloat(rgb >> 16) / 255,
            green: CGFloat(rgb >> 8 & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
}

extension Color {
    init(rgb: UInt32) { self.init(nsColor: NSColor(rgb: rgb)) }
}

// Terminal palettes follow the Ghostty presets listed in ThemeCredits.txt.
enum AppTheme: String, CaseIterable {
    case companion = "Flag Companion"
    case unix = "Unix"
    case oficina = "Oficina"
    case tokyoNight = "Tokyo Night"
    case gruvbox = "Gruvbox Dark"
    case nord = "Nord"
    case mocha = "Catppuccin Mocha"
    case dracula = "Dracula"
    case rosePine = "Rosé Pine"
    case solarized = "Solarized Dark"
    case oneDark = "One Dark"
    case everforest = "Everforest"
    var palette: Palette {
        switch self {
        case .companion:
            Palette(
                base: 0x141914, surface: 0x20271E, edge: 0x465442, text: 0xE2E8DE,
                secondary: 0xACB9A6, accent: 0x98D78D, terminal: 0x0F130F, cursor: 0x98D78D,
                selection: 0x465442,
                ansi: [
                    0x191E21, 0xDE776F, 0x98D78D, 0xDFB577, 0x82A6C1, 0xB7A3C5, 0x76B9B4, 0xC4CDCA,
                    0x697779, 0xF38D85, 0x94DFAF, 0xEFC78B, 0x9FBFD9, 0xCCBADA, 0x90D3CC, 0xE9EFEC,
                ])
        case .unix:
            Palette(
                base: 0x000000, surface: 0x090A0B, edge: 0xABAFB4, text: 0xF3F5F7,
                secondary: 0xB7BDC3, accent: 0xE1E5E8, terminal: 0x000000, cursor: 0xBDE9FF,
                selection: 0x374854,
                ansi: [
                    0x202124, 0xEF8888, 0x95E58B, 0xE4D795, 0x98BCE6, 0xCDB5DB, 0xA2D4DC, 0xDDE1E4,
                    0x868B92, 0xFFA6A6, 0xB5FFA8, 0xFFF1AD, 0xBDE9FF, 0xE8CCFA, 0xC6F4FA, 0xFFFFFF,
                ])
        case .oficina:
            Palette(
                base: 0x171614, surface: 0x26231F, edge: 0x887D69, text: 0xF6F1E6,
                secondary: 0xC5BBA9, accent: 0xFFBF00, terminal: 0x10100F, cursor: 0xFFBF00,
                selection: 0x614717,
                ansi: [
                    0x282521, 0xFF7663, 0xADCF81, 0xFFBF00, 0x8CB8D9, 0xDB9BAE, 0x78C5BC, 0xE9DECB,
                    0x918777, 0xFF9E82, 0xCDEB99, 0xFFDA65, 0xB9DBF4, 0xFFC5D6, 0xA9E5D8, 0xFFF9EE,
                ])
        case .tokyoNight:
            Palette(
                base: 0x20212D, surface: 0x282A38, edge: 0x383A4B, text: 0xC0CAF5,
                secondary: 0xB1B1B5, accent: 0x7AA2F7, terminal: 0x1A1B26, cursor: 0xC0CAF5,
                selection: 0x283457,
                ansi: [
                    0x15161E, 0xF7768E, 0x9ECE6A, 0xE0AF68, 0x7AA2F7, 0xBB9AF7, 0x7DCFFF, 0xA9B1D6,
                    0x414868, 0xF7768E, 0x9ECE6A, 0xE0AF68, 0x7AA2F7, 0xBB9AF7, 0x7DCFFF, 0xC0CAF5,
                ])
        case .gruvbox:
            Palette(
                base: 0x2F2E2D, surface: 0x393734, edge: 0x4B4841, text: 0xEBDBB2,
                secondary: 0xB6B6B6, accent: 0xD79921, terminal: 0x282828, cursor: 0xEBDBB2,
                selection: 0x665C54,
                ansi: [
                    0x282828, 0xCC241D, 0x98971A, 0xD79921, 0x458588, 0xB16286, 0x689D6A, 0xA89984,
                    0x928374, 0xFB4934, 0xB8BB26, 0xFABD2F, 0x83A598, 0xD3869B, 0x8EC07C, 0xEBDBB2,
                ])
        case .nord:
            Palette(
                base: 0x343A46, surface: 0x3C424E, edge: 0x4D535E, text: 0xD8DEE9,
                secondary: 0xB8BABE, accent: 0x88C0D0, terminal: 0x2E3440, cursor: 0xECEFF4,
                selection: 0xECEFF4,
                ansi: [
                    0x3B4252, 0xBF616A, 0xA3BE8C, 0xEBCB8B, 0x81A1C1, 0xB48EAD, 0x88C0D0, 0xE5E9F0,
                    0x596377, 0xBF616A, 0xA3BE8C, 0xEBCB8B, 0x81A1C1, 0xB48EAD, 0x8FBCBB, 0xECEFF4,
                ])
        case .mocha:
            Palette(
                base: 0x242435, surface: 0x2D2E3F, edge: 0x3E3F52, text: 0xCDD6F4,
                secondary: 0xB2B2B8, accent: 0xF5C2E7, terminal: 0x1E1E2E, cursor: 0xF5E0DC,
                selection: 0xF5E0DC,
                ansi: [
                    0x45475A, 0xF38BA8, 0xA6E3A1, 0xF9E2AF, 0x89B4FA, 0xF5C2E7, 0x94E2D5, 0xBAC2DE,
                    0x585B70, 0xF7AEC2, 0xC2ECBF, 0xFCD682, 0xAECCFC, 0xF398DA, 0xB1EAE1, 0xA6ADC8,
                ])
        case .dracula:
            Palette(
                base: 0x2F313D, surface: 0x3A3C46, edge: 0x4D4F58, text: 0xF8F8F2,
                secondary: 0xB6B7BB, accent: 0xBD93F9, terminal: 0x282A36, cursor: 0xF8F8F2,
                selection: 0x44475A,
                ansi: [
                    0x21222C, 0xFF5555, 0x50FA7B, 0xF1FA8C, 0xBD93F9, 0xFF79C6, 0x8BE9FD, 0xF8F8F2,
                    0x6272A4, 0xFF6E6E, 0x69FF94, 0xFFFFA5, 0xD6ACFF, 0xFF92DF, 0xA4FFFF, 0xFFFFFF,
                ])
        case .rosePine:
            Palette(
                base: 0x201E2B, surface: 0x2A2836, edge: 0x3D3B49, text: 0xE0DEF4,
                secondary: 0xB1B0B5, accent: 0xEBBCBA, terminal: 0x191724, cursor: 0xE0DEF4,
                selection: 0x403D52,
                ansi: [
                    0x26233A, 0xEB6F92, 0x31748F, 0xF6C177, 0x9CCFD8, 0xC4A7E7, 0xEBBCBA, 0xE0DEF4,
                    0x6E6A86, 0xEB6F92, 0x31748F, 0xF6C177, 0x9CCFD8, 0xC4A7E7, 0xEBBCBA, 0xE0DEF4,
                ])
        case .solarized:
            Palette(
                base: 0x052F39, surface: 0x0B343E, edge: 0x183E47, text: 0x839496,
                secondary: 0xA8B7BB, accent: 0x52B4EB, terminal: 0x002B36, cursor: 0x839496,
                selection: 0x073642,
                ansi: [
                    0x073642, 0xDC322F, 0x859900, 0xB58900, 0x268BD2, 0xD33682, 0x2AA198, 0xEEE8D5,
                    0x335E69, 0xCB4B16, 0x586E75, 0x657B83, 0x839496, 0x6C71C4, 0x93A1A1, 0xFDF6E3,
                ])
        case .oneDark:
            Palette(
                base: 0x262A30, surface: 0x2D3138, edge: 0x3A3E46, text: 0xABB2BF,
                secondary: 0xB4B5B7, accent: 0x61AFEF, terminal: 0x21252B, cursor: 0xABB2BF,
                selection: 0x323844,
                ansi: [
                    0x21252B, 0xE06C75, 0x98C379, 0xE5C07B, 0x61AFEF, 0xC678DD, 0x56B6C2, 0xABB2BF,
                    0x767676, 0xE06C75, 0x98C379, 0xE5C07B, 0x61AFEF, 0xC678DD, 0x56B6C2, 0xABB2BF,
                ])
        case .everforest:
            Palette(
                base: 0x292F32, surface: 0x323739, edge: 0x434644, text: 0xD3C6AA,
                secondary: 0xB4B7B8, accent: 0xA7C080, terminal: 0x232A2E, cursor: 0xE69875,
                selection: 0x543A48,
                ansi: [
                    0x7A8478, 0xE67E80, 0xA7C080, 0xDBBC7F, 0x7FBBB3, 0xD699B6, 0x83C092, 0xF2EFDF,
                    0xA6B0A0, 0xF85552, 0x8DA101, 0xDFA000, 0x3A94C5, 0xDF69BA, 0x35A77C, 0xFFFBEF,
                ])
        }
    }

    var solidTabs: Bool { self == .unix || self == .oficina }
    var accent: Color { Color(rgb: palette.accent) }
    var surface: Color { Color(rgb: palette.surface) }
    var base: Color { Color(rgb: palette.base) }
}

extension EnvironmentValues {
    @Entry var appTheme: AppTheme = .companion
    @Entry var workspaceTabNumber: Int = 1
    @Entry var terminalTheme: AppTheme = .companion
}

private struct AppearanceModifier: ViewModifier {
    @AppStorage("appearance.app") private var app: AppTheme = .companion
    @AppStorage("appearance.terminal") private var terminal: AppTheme = .companion
    @AppStorage("appearance.sync") private var sync = true

    func body(content: Content) -> some View {
        content
            .environment(\.appTheme, app)
            .environment(\.terminalTheme, sync ? app : terminal)
            .foregroundStyle(Color(rgb: app.palette.text))
            .tint(app.accent)
            .background(app.base)
            .preferredColorScheme(.dark)
    }
}

extension View {
    func companionAppearance() -> some View { modifier(AppearanceModifier()) }
}

struct PrimaryActionStyle: ButtonStyle {
    @Environment(\.appTheme) private var theme
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.medium))
            .foregroundStyle(Color(rgb: theme.palette.terminal))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(theme.accent, in: RoundedRectangle(cornerRadius: 2))
            .contentShape(Rectangle())
            .opacity(enabled ? (configuration.isPressed ? 0.78 : 1) : 0.46)
    }
}

struct TerminalFont: Equatable {
    static let sizeRange = 9...32
    let family: String
    let size: Int

    private static func fixedPitch(_ family: String, size: CGFloat) -> NSFont? {
        guard !family.isEmpty,
            let font = NSFontManager.shared.font(
                withFamily: family, traits: [], weight: 5, size: size),
            font.isFixedPitch
        else { return nil }
        return font
    }

    static let families = NSFontManager.shared.availableFontFamilies.filter {
        fixedPitch($0, size: 13) != nil
    }.sorted()

    var resolved: NSFont {
        let points = CGFloat(min(max(size, Self.sizeRange.lowerBound), Self.sizeRange.upperBound))
        return Self.fixedPitch(family, size: points)
            ?? .monospacedSystemFont(ofSize: points, weight: .regular)
    }
}

struct AppearanceSettings: View {
    @AppStorage("appearance.fontFamily") private var family = ""
    @AppStorage("appearance.fontSize") private var size = 13
    @AppStorage("appearance.app") private var app: AppTheme = .companion
    @AppStorage("appearance.terminal") private var terminal: AppTheme = .companion
    @AppStorage("appearance.sync") private var sync = true

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Appearance", systemImage: "paintpalette").font(.title2.bold())
            HStack(spacing: 16) {
                Picker("Terminal font", selection: $family) {
                    Text("System Mono").tag("")
                    if !family.isEmpty && !TerminalFont.families.contains(family) {
                        Text("\(family) (unavailable)").tag(family)
                    }
                    ForEach(TerminalFont.families, id: \.self) { Text($0).tag($0) }
                }
                Stepper("\(size) pt", value: $size, in: TerminalFont.sizeRange)
                    .monospacedDigit()
                Button("Reset Font") {
                    family = ""
                    size = 13
                }
            }
            ThemePicker(
                app: $app, terminal: $terminal, sync: $sync,
                previewFont: TerminalFont(family: family, size: size).resolved)
        }
        .padding(22)
        .frame(width: 690)
    }
}

struct ThemeSelection {
    var app: AppTheme
    var terminal: AppTheme
    var sync: Bool

    init(_ defaults: UserDefaults = .standard) {
        app =
            defaults.string(forKey: "appearance.app").flatMap(AppTheme.init(rawValue:))
            ?? .companion
        terminal =
            defaults.string(forKey: "appearance.terminal").flatMap(AppTheme.init(rawValue:))
            ?? .companion
        sync = defaults.object(forKey: "appearance.sync") as? Bool ?? true
    }

    func save(to defaults: UserDefaults) {
        defaults.set(app.rawValue, forKey: "appearance.app")
        defaults.set(terminal.rawValue, forKey: "appearance.terminal")
        defaults.set(sync, forKey: "appearance.sync")
    }
}

struct ThemePicker: View {
    @Binding var app: AppTheme
    @Binding var terminal: AppTheme
    @Binding var sync: Bool
    var previewFont: NSFont = .monospacedSystemFont(ofSize: 13, weight: .regular)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 12) {
                ForEach(AppTheme.allCases, id: \.self) { theme in
                    Button {
                        app = theme
                    } label: {
                        VStack {
                            HStack(spacing: 4) {
                                ForEach(1...6, id: \.self) { index in
                                    RoundedRectangle(cornerRadius: 3)
                                        .fill(Color(rgb: theme.palette.ansi[index]))
                                        .frame(width: 10, height: 20)
                                }
                            }
                            .padding(10)
                            .background(
                                Color(rgb: theme.palette.terminal),
                                in: RoundedRectangle(cornerRadius: 2))
                            Text(theme.rawValue).font(.caption).lineLimit(1).minimumScaleFactor(
                                0.85)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(theme.surface, in: RoundedRectangle(cornerRadius: 2))
                        .foregroundStyle(Color(rgb: theme.palette.text))
                        .overlay(
                            RoundedRectangle(cornerRadius: 2).stroke(
                                theme == app ? app.accent : .clear, lineWidth: 2))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(theme == app ? .isSelected : [])
                }
            }
            Divider()
            Toggle("Sync terminal with app", isOn: $sync)
            if !sync {
                Picker("Terminal", selection: $terminal) {
                    ForEach(AppTheme.allCases, id: \.self) { theme in
                        Text(theme.rawValue).tag(theme)
                    }
                }
            }
            let palette = (sync ? app : terminal).palette
            HStack {
                Text("❯").foregroundStyle(Color(rgb: palette.ansi[2]))
                Text("ls").foregroundStyle(Color(rgb: palette.text))
                Text("files/   notes/   logs/").foregroundStyle(Color(rgb: palette.ansi[12]))
            }
            .font(Font(previewFont)).lineLimit(1).padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(rgb: palette.terminal), in: RoundedRectangle(cornerRadius: 2))
        }
    }
}
