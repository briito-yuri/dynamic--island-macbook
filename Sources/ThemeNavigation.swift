import SwiftUI

struct ThemeNavigation: View {
    let theme: IslandTheme
    let selected: IslandTab
    let select: (IslandTab) -> Void

    private var palette: ThemePalette { theme.palette }

    var body: some View {
        switch theme {
        case .tide:
            VStack(spacing: 5) {
                ForEach(IslandTab.allCases, id: \.self) { tab in
                    control(tab) {
                        Label(tab.rawValue, systemImage: tab.symbol)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8).frame(height: 33)
                            .background(selected == tab ? palette.tab : .clear, in: .rect(cornerRadius: 9))
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(10).frame(width: 112)
            .background(palette.row.opacity(0.44))

        case .graphite:
            HStack(spacing: 0) {
                ForEach(IslandTab.allCases, id: \.self) { tab in
                    control(tab) {
                        Text(tab.rawValue)
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .frame(maxWidth: .infinity, minHeight: 25)
                            .background(selected == tab ? palette.tab : .clear, in: .rect(cornerRadius: 3))
                    }
                }
            }
            .padding(3).background(palette.row, in: .rect(cornerRadius: 5))
            .padding(.horizontal, 20).frame(height: 37)

        case .aurora:
            HStack(spacing: 8) {
                ForEach(IslandTab.allCases, id: \.self) { tab in
                    control(tab) {
                        VStack(spacing: 3) {
                            Image(systemName: tab.symbol).font(.system(size: 13))
                            Text(tab.rawValue).font(.system(size: 10, weight: .semibold))
                        }
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(selected == tab ? palette.tab : palette.row.opacity(0.65),
                                    in: .rect(cornerRadius: 12))
                    }
                }
            }.padding(.horizontal, 20).frame(height: 49)

        case .ember:
            HStack(spacing: 12) {
                ForEach(IslandTab.allCases, id: \.self) { tab in
                    control(tab) {
                        VStack(spacing: 5) {
                            Text(tab.rawValue).font(.system(size: 12, weight: .semibold, design: .rounded))
                            Capsule().fill(selected == tab ? palette.accent : .clear).frame(width: 34, height: 2)
                        }.frame(maxWidth: .infinity, minHeight: 30)
                    }
                }
            }.overlay(alignment: .bottom) { Rectangle().fill(palette.track.opacity(0.55)).frame(height: 1) }
                .padding(.horizontal, 20).frame(height: 38)

        case .porcelain:
            HStack(spacing: 10) {
                ForEach(IslandTab.allCases, id: \.self) { tab in
                    control(tab) {
                        Text(tab.rawValue).font(.system(size: 13, weight: .semibold, design: .serif))
                            .padding(.horizontal, 12).frame(minHeight: 29)
                            .background(selected == tab ? palette.tab : .clear, in: Capsule())
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 43)
            .overlay(alignment: .bottom) { Rectangle().fill(palette.track.opacity(0.5)).frame(height: 1) }
            .padding(.horizontal, 20)

        case .original, .glass, .clearGlass:
            HStack(spacing: theme == .clearGlass ? 10 : 6) {
                ForEach(IslandTab.allCases, id: \.self) { tab in
                    control(tab) {
                        transparentTab(tab)
                    }
                }
            }.padding(.horizontal, 20).frame(height: theme == .clearGlass ? 46 : 42)
        }
    }

    @ViewBuilder private func transparentTab(_ tab: IslandTab) -> some View {
        let title = Text(tab.rawValue)
            .font(.system(size: 12, weight: selected == tab ? .semibold : .regular))
            .frame(maxWidth: .infinity, minHeight: 28)
        if theme.isGlass {
            let active = selected == tab
            let blue = Color(red: 0.52, green: 0.76, blue: 1)
            let shape = RoundedRectangle(cornerRadius: 14)
            title.background {
                shape.fill(.black.opacity(0.24))
                    .overlay {
                        shape.fill(LinearGradient(colors: [
                            blue.opacity(active ? 0.46 : 0.27),
                            blue.opacity(active ? 0.19 : 0.06)
                        ], startPoint: .top, endPoint: .bottom))
                    }
                    .overlay {
                        shape.strokeBorder(LinearGradient(colors: [
                            palette.accent.opacity(active ? 0.75 : 0.45),
                            blue.opacity(active ? 0.26 : 0.16)
                        ], startPoint: .top, endPoint: .bottom))
                    }
            }
        } else {
            title.background(selected == tab ? palette.tab : .clear, in: .rect(cornerRadius: 8))
        }
    }

    private func control<Label: View>(_ tab: IslandTab, @ViewBuilder label: () -> Label) -> some View {
        Button { select(tab) } label: {
            label().contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(selected == tab ? palette.accent : palette.muted)
        .accessibilityAddTraits(selected == tab ? .isSelected : [])
    }
}
