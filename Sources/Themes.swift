import AppKit
import SwiftUI

enum IslandTheme: String, CaseIterable, Identifiable {
    case original, glass, clearGlass, graphite, aurora, ember, tide, porcelain

    var id: Self { self }

    var name: String {
        switch self {
        case .original: "Original"
        case .glass: "Liquid Glass Fosco"
        case .clearGlass: "Liquid Glass Transparente"
        case .graphite: "Grafite"
        case .aurora: "Aurora"
        case .ember: "Brasa"
        case .tide: "Maré"
        case .porcelain: "Porcelana"
        }
    }

    static let preference = "ilha.theme"

    var isGlass: Bool { self == .glass || self == .clearGlass }

    var windowWidth: CGFloat { self == .tide ? 664 : 600 }

    var windowRadius: CGFloat {
        switch self {
        case .graphite: 13
        case .aurora: 33
        case .clearGlass, .porcelain: 29
        case .original, .glass, .ember, .tide: 22
        }
    }

    var palette: ThemePalette {
        switch self {
        case .original: ThemePalette(0x08080C, 0x191921, 0x2C2542, 0xBEACFF, 0xF4F1FE, 0xAAA6BA, 0x393646)
        case .glass: ThemePalette(0x201A36, 0x323852, 0x4B5576, 0xD6F3FF, 0xFFFFFF, 0xF1EDFF, 0x64759B, glass: true)
        case .clearGlass: ThemePalette(0x14161D, 0x333841, 0x464B57, 0xE1F0FF, 0xFFFFFF, 0xF0F3F9, 0x74808D, glass: true, clear: true)
        case .graphite: ThemePalette(0x24272E, 0x343942, 0x424852, 0xE6E8E9, 0xF9FAFB, 0xBEC5CB, 0x636974, titleDesign: .monospaced)
        case .aurora: ThemePalette(0x102B32, 0x184047, 0x24535A, 0x78F1D2, 0xF1FFF9, 0xB2DEDB, 0x397D70)
        case .ember: ThemePalette(0x391E28, 0x522D36, 0x653A44, 0xFFB58A, 0xFFF2E9, 0xEABDB5, 0x9B645C, titleDesign: .rounded)
        case .tide: ThemePalette(0x152745, 0x223D66, 0x2D4C78, 0x8DD1FF, 0xF3F9FF, 0xBAD1EE, 0x4D7DB2)
        case .porcelain: ThemePalette(0xFFF8F3, 0xE7DAEE, 0xE0CFEA, 0x744E91, 0x322842, 0x5B4D65, 0xB49DC7, titleDesign: .serif)
        }
    }
}

struct ThemePalette {
    let shell: Color
    let row: Color
    let tab: Color
    let accent: Color
    let text: Color
    let muted: Color
    let track: Color
    let glass: Bool
    let clear: Bool
    let titleDesign: Font.Design

    init(_ shell: UInt32, _ row: UInt32, _ tab: UInt32, _ accent: UInt32,
         _ text: UInt32, _ muted: UInt32, _ track: UInt32, glass: Bool = false, clear: Bool = false,
         titleDesign: Font.Design = .default) {
        self.glass = glass
        self.clear = clear
        self.titleDesign = titleDesign
        self.shell = Self.color(shell)
        self.row = Self.color(row)
        self.tab = Self.color(tab)
        self.accent = Self.color(accent)
        self.text = Self.color(text)
        self.muted = Self.color(muted)
        self.track = Self.color(track)
    }

    private static func color(_ value: UInt32) -> Color {
        Color(red: Double(value >> 16) / 255, green: Double((value >> 8) & 255) / 255, blue: Double(value & 255) / 255)
    }

    func title(_ title: String) -> some View {
        Text(title).font(.system(size: 23, weight: .bold, design: titleDesign)).foregroundStyle(text)
    }
}

private enum PaletteKey: EnvironmentKey {
    static let defaultValue = IslandTheme.original.palette
}

extension EnvironmentValues {
    var islandPalette: ThemePalette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }
}

struct ThemeSurface: View {
    let theme: IslandTheme
    let cornerRadius: CGFloat

    var body: some View {
        if theme.isGlass {
            GlassBackdrop(clear: theme == .clearGlass, cornerRadius: cornerRadius)
                .id(theme)
        } else {
            theme.palette.shell
        }
    }
}

private struct GlassBackdrop: NSViewRepresentable {
    let clear: Bool
    let cornerRadius: CGFloat

    func makeNSView(context: Context) -> NSView {
        if #available(macOS 26, *), clear {
            let glass = makeGlass()
            glass.alphaValue = 0.28
            return glass
        }

        let backing = NSVisualEffectView()
        backing.blendingMode = .behindWindow
        backing.material = .hudWindow
        backing.state = .active
        backing.alphaValue = clear ? 0.24 : 0.78
        if #available(macOS 26, *), !clear {
            let glass = makeGlass()
            glass.alphaValue = 0.32
            glass.frame = backing.bounds
            glass.autoresizingMask = [.width, .height]
            backing.addSubview(glass)
        }
        return backing
    }

    func updateNSView(_ view: NSView, context: Context) {
        if #available(macOS 26, *) {
            let glass = (view as? NSGlassEffectView) ?? (view.subviews.first as? NSGlassEffectView)
            glass?.cornerRadius = cornerRadius
        }
    }

    @available(macOS 26, *)
    private func makeGlass() -> NSGlassEffectView {
        let glass = NSGlassEffectView()
        glass.style = .clear
        glass.cornerRadius = cornerRadius
        return glass
    }
}

extension View {
    func islandCard(_ palette: ThemePalette, radius: CGFloat, outlined: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius)
        let fill = palette.glass ? palette.shell.opacity(palette.clear ? 0.34 : 0.48) : palette.row
        let border = palette.glass ? palette.accent.opacity(0.15) : (outlined ? palette.tab : .clear)
        return self.background {
            shape.fill(fill).strokeBorder(border)
        }
    }

    @ViewBuilder func islandControl(_ palette: ThemePalette, radius: CGFloat = 8,
                                    subtle: Bool = false) -> some View {
        if palette.glass {
            let shape = RoundedRectangle(cornerRadius: radius)
            self.background {
                shape.fill(palette.row.opacity(subtle ? 0.46 : 0.68))
                    .strokeBorder(palette.text.opacity(subtle ? 0.10 : 0.18), lineWidth: 1)
            }
        } else {
            self.background(subtle ? palette.row : palette.tab, in: .rect(cornerRadius: radius))
        }
    }
}
