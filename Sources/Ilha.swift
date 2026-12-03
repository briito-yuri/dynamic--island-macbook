import AppKit
import SwiftUI

enum IslandTab: String, CaseIterable {
    case agents = "Agentes"
    case files = "Arquivos"
    case mixer = "Mixer"
    case agenda = "Agenda"
    case weather = "Clima"

    var symbol: String {
        switch self {
        case .agents: "bolt.horizontal.circle"
        case .files: "folder"
        case .mixer: "slider.horizontal.3"
        case .agenda: "calendar"
        case .weather: "cloud.sun"
        }
    }

    var height: CGFloat {
        switch self {
        case .agents: 347
        case .agenda, .weather: 373
        case .files, .mixer: 458
        }
    }
}

@MainActor
final class IslandModel: ObservableObject {
    @Published var theme = IslandTheme(rawValue: UserDefaults.standard.string(forKey: IslandTheme.preference) ?? "") ?? .original
    @Published var sessions: [AgentSession] = []
    @Published var scanning = true
    @Published var expanded = false
    @Published var attached = false
    @Published var capHeight: CGFloat = 0
    @Published var capWidth: CGFloat = 0
    @Published var wingWidth: CGFloat = 72
    @Published var tab = IslandTab.agents
    @Published var externalMixer = false
    @Published var receivingFiles = false
    var keyboardInteraction = false
    let mixer = Mixer()
    let playback = Playback()
    let weatherPlaces = WeatherPlaces()
    let fileTray = FileTray()
    let alarms = Alarms()
}

private final class IslandWindow: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
private enum IslandPlacement {
    struct Layout {
        let body: CGRect
        let cap: CGRect?
        let compact: CGRect
        let wing: CGFloat
    }

    static func layout(on screen: NSScreen, expanded: Bool, height: CGFloat, windowWidth: CGFloat = 600) -> Layout {
        let desktop = screen.frame
        let notch = screen.auxiliaryTopLeftArea.flatMap { left in
            screen.auxiliaryTopRightArea.map { right in (left.maxX, right.minX) }
        }
        let center = notch.map { ($0.0 + $0.1) / 2 } ?? desktop.midX
        let barHeight = max(screen.safeAreaInsets.top, desktop.maxY - screen.visibleFrame.maxY)
        let wing: CGFloat = 72
        let cap: CGRect?
        if let (left, right) = notch, right > left, screen.safeAreaInsets.top > 0 {
            cap = CGRect(x: left - wing, y: desktop.maxY - screen.safeAreaInsets.top,
                         width: right - left + wing * 2, height: screen.safeAreaInsets.top)
        } else {
            cap = nil
        }
        let width = min(expanded ? windowWidth : 206, desktop.width)
        let bodyHeight = expanded ? height + (cap?.height ?? 0) : 29
        let top = cap?.maxY ?? desktop.maxY - barHeight
        // The center lies under the camera. The rendered controls occupy the
        // two 72-point wings outside the camera's measured bounds.
        let compact = cap.map { CGRect(x: $0.minX, y: desktop.maxY - barHeight, width: $0.width, height: barHeight) }
            ?? CGRect(x: center - 110, y: desktop.maxY - barHeight - 33, width: 220, height: 30)
        return Layout(body: CGRect(x: center - width / 2, y: top - bodyHeight, width: width, height: bodyHeight),
                      cap: cap, compact: compact, wing: wing)
    }

    static var screen: NSScreen? {
        NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.screens.first
    }
}

@MainActor
final class IslandDelegate: NSObject, NSApplicationDelegate {
    private var panel: IslandWindow!
    private var cap: IslandWindow!
    private var escapeMonitor: Any?
    private var hoverTimer: Timer?
    private var hoverSince: Date?
    private var exitSince: Date?
    private var suppressHover = false
    private var permissionWindow: NSWindow?
    private var filePicker: NSOpenPanel?
    private let model = IslandModel()
    private var scanTask: Task<Void, Never>?
    private var audioTask: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let arguments = ProcessInfo.processInfo.arguments
        if let option = arguments.firstIndex(of: "--tema"), arguments.indices.contains(option + 1),
           let theme = IslandTheme(rawValue: arguments[option + 1]) {
            model.theme = theme
        }
        let routes: [(String, IslandTab)] = [
            ("--agentes", .agents), ("--arquivos", .files), ("--mixer", .mixer),
            ("--agenda", .agenda), ("--clima", .weather)
        ]
        if let route = routes.first(where: { arguments.contains($0.0) }) {
            model.expanded = true
            model.tab = route.1
        }

        let overlayLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 1)
        panel = makePanel("Dynamic Island Mac", level: overlayLevel)
        cap = makePanel("Dynamic Island Mac · Barra", level: .statusBar)
        cap.hasShadow = false
        cap.contentView = fileDropHost(NotchCap(model: model, alarms: model.alarms,
            toggle: { [weak self] in self?.toggle() }).preferredColorScheme(.dark))
        panel.contentView = fileDropHost(IslandView(model: model, select: { [weak self] tab in
            self?.model.tab = tab
            self?.place()
        }, toggle: { [weak self] in self?.toggle() }, permissions: { [weak self] in self?.offerPermissions(firstLaunch: false) }, takeKeyboardFocus: { [weak self] in
            self?.model.keyboardInteraction = true
            NSApp.activate(ignoringOtherApps: true)
            self?.panel?.makeKey()
        }, releaseKeyboardFocus: { [weak self] in self?.model.keyboardInteraction = false },
           chooseFiles: { [weak self] in self?.chooseFiles() }).preferredColorScheme(.dark))
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.model.expanded, event.keyCode == 53,
                  (event.window === self.panel || event.window === self.cap) else { return event }
            self.toggle()
            return nil
        }
        place()
        if !arguments.contains("--sem-configuracao") {
            DispatchQueue.main.async { [weak self] in self?.offerPermissions(firstLaunch: true) }
        }
        if model.expanded { exitSince = Date().addingTimeInterval(4) }
        let timer = Timer(timeInterval: 0.05, target: self, selector: #selector(updateHover), userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .common)
        hoverTimer = timer
        NotificationCenter.default.addObserver(self, selector: #selector(place), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        let workspaceEvents = NSWorkspace.shared.notificationCenter
        workspaceEvents.addObserver(self, selector: #selector(restoreWindowOrder),
                                    name: NSWorkspace.didActivateApplicationNotification, object: nil)
        workspaceEvents.addObserver(self, selector: #selector(restoreWindowOrder),
                                    name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        workspaceEvents.addObserver(self, selector: #selector(restoreWindowOrder),
                                    name: NSWorkspace.didWakeNotification, object: nil)
        Task { await model.alarms.refresh() }
        scanTask = Task {
            while !Task.isCancelled {
                let sessions = await Task.detached(priority: .utility) { Sessions.scan() }.value
                model.sessions = sessions
                model.scanning = false
                try? await Task.sleep(for: .seconds(6))
            }
        }
        audioTask = Task {
            while !Task.isCancelled {
                model.externalMixer = !NSRunningApplication.runningApplications(
                    withBundleIdentifier: "local.brito.mixer-de-som").isEmpty
                if model.externalMixer { model.mixer.releaseAudioControls() }
                if (model.expanded && model.tab == .mixer) || !model.mixer.levels.isEmpty {
                    model.mixer.refresh()
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func offerPermissions(firstLaunch: Bool) {
        let key = "ilha.permissions.setup.v1"
        if firstLaunch, UserDefaults.standard.bool(forKey: key) { return }
        if model.expanded { toggle() }
        NSApp.activate(ignoringOtherApps: true)
        if let permissionWindow, permissionWindow.isVisible {
            permissionWindow.makeKeyAndOrderFront(nil)
            return
        }

        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 420, height: 270),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "Permissões"
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: PermissionSetupView(
            configure: { [alarms = model.alarms, locations = model.weatherPlaces] in
                let issues = await InitialPermissions.configure(alarms: alarms, locations: locations)
                UserDefaults.standard.set(true, forKey: key)
                return issues
            },
            close: { [weak window] in
                UserDefaults.standard.set(true, forKey: key)
                window?.orderOut(nil)
            }
        ))
        window.center()
        permissionWindow = window
        window.makeKeyAndOrderFront(nil)
    }

    private func chooseFiles() {
        if let filePicker {
            filePicker.makeKeyAndOrderFront(nil)
            return
        }
        if model.expanded { toggle() }
        NSApp.activate(ignoringOtherApps: true)
        let picker = NSOpenPanel()
        picker.title = "Adicionar arquivos"
        picker.prompt = "Adicionar"
        picker.canChooseFiles = true
        picker.canChooseDirectories = false
        picker.allowsMultipleSelection = true
        filePicker = picker
        picker.begin { [weak self, weak picker] response in
            guard let self else { return }
            defer { self.filePicker = nil }
            if response == .OK, let picker {
                self.model.fileTray.add(picker.urls)
                self.model.tab = .files
                self.model.expanded = true
                self.exitSince = Date().addingTimeInterval(4)
                self.place()
            }
        }
    }

    private func fileDropHost<Content: View>(_ view: Content) -> FinderDropHost<Content> {
        let host = FinderDropHost(rootView: view)
        host.registerFileDrops()
        host.targetChanged = { [weak self] active in self?.model.receivingFiles = active }
        host.receiveFiles = { [weak self] urls in
            guard let self, self.model.fileTray.add(urls) else { return false }
            // Leave the existing destination in place until AppKit completes the drop.
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.model.tab = .files
                self.model.expanded = true
                self.model.keyboardInteraction = false
                self.exitSince = Date().addingTimeInterval(4)
                self.place()
            }
            return true
        }
        return host
    }

    private func makePanel(_ title: String, level: NSWindow.Level) -> IslandWindow {
        let window = IslandWindow(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                  backing: .buffered, defer: false)
        window.title = title
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.level = level
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        return window
    }

    private func toggle() {
        model.expanded.toggle()
        if !model.expanded { suppressHover = true; model.keyboardInteraction = false }
        hoverSince = nil
        exitSince = nil
        place()
    }

    @objc private func updateHover() {
        guard permissionWindow?.isVisible != true, filePicker == nil, NSApp.modalWindow == nil, panel.attachedSheet == nil,
              NSEvent.pressedMouseButtons == 0 else { return }
        if model.expanded && model.keyboardInteraction {
            if panel.isKeyWindow && (model.tab == .weather || model.tab == .agenda) { return }
            model.keyboardInteraction = false
        }
        let point = NSEvent.mouseLocation
        let collapsed = cap.isVisible ? cap.frame : panel.frame
        let now = Date()
        if model.expanded {
            if panel.frame.insetBy(dx: -4, dy: -4).contains(point) {
                exitSince = nil
            } else {
                if exitSince == nil { exitSince = now }
                if now.timeIntervalSince(exitSince ?? now) > 0.45 { toggle() }
            }
        } else if collapsed.contains(point) {
            guard !suppressHover else { return }
            if hoverSince == nil { hoverSince = now }
            if now.timeIntervalSince(hoverSince ?? now) > 0.17 { toggle() }
        } else {
            hoverSince = nil
            suppressHover = false
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        hoverTimer?.invalidate()
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        scanTask?.cancel()
        audioTask?.cancel()
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        model.mixer.releaseAudioControls()
    }

    @objc private func restoreWindowOrder() {
        place()
        // Space and wake notifications can fire before WindowServer finishes moving the windows.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
            guard let self else { return }
            let visibleWindow = self.model.expanded ? self.panel : self.cap
            if let visibleWindow, !visibleWindow.isVisible || !visibleWindow.isOnActiveSpace {
                self.place()
            }
        }
    }

    @objc private func place() {
        guard let screen = IslandPlacement.screen else { return }
        let layout = IslandPlacement.layout(on: screen, expanded: model.expanded, height: model.tab.height,
                                            windowWidth: model.theme.windowWidth)
        model.attached = layout.cap != nil
        model.capHeight = layout.cap?.height ?? 0
        model.capWidth = layout.cap?.width ?? 0
        model.wingWidth = layout.wing
        if !model.expanded {
            if cap.frame != layout.compact { cap.setFrame(layout.compact, display: true, animate: false) }
            cap.orderFrontRegardless()
        } else {
            cap.orderOut(nil)
        }
        if model.expanded {
            if panel.frame != layout.body { panel.setFrame(layout.body, display: true, animate: false) }
            panel.orderFrontRegardless()
        } else {
            panel.orderOut(nil)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        model.expanded = true
        exitSince = Date().addingTimeInterval(4)
        place()
        return false
    }
}

struct IslandMark: View {
    @Environment(\.islandPalette) private var palette

    var body: some View {
        ZStack {
            Sides().stroke(palette.text, style: StrokeStyle(lineWidth: 1.65, lineCap: .round, lineJoin: .round))
            Circle().fill(palette.accent).frame(width: 3.7, height: 3.7)
        }
    }

    private struct Sides: Shape {
        func path(in rect: CGRect) -> Path {
            let scale = min(rect.width, rect.height) / 24
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: rect.midX + (x - 12) * scale, y: rect.midY + (y - 12) * scale)
            }
            var path = Path()
            path.move(to: point(8, 5))
            path.addLine(to: point(7, 5))
            path.addQuadCurve(to: point(3, 9), control: point(3, 5))
            path.addLine(to: point(3, 15))
            path.addQuadCurve(to: point(7, 19), control: point(3, 19))
            path.addLine(to: point(8, 19))
            path.move(to: point(16, 5))
            path.addLine(to: point(17, 5))
            path.addQuadCurve(to: point(21, 9), control: point(21, 5))
            path.addLine(to: point(21, 15))
            path.addQuadCurve(to: point(17, 19), control: point(21, 19))
            path.addLine(to: point(16, 19))
            return path
        }
    }
}

struct NotchCap: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var alarms: Alarms
    let toggle: () -> Void
    private var palette: ThemePalette { model.theme.palette }

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 0) {
                leftWing
                    .frame(width: model.wingWidth).frame(maxHeight: .infinity)
                    .accessibilityHidden(true)
                Spacer(minLength: 0)
                if model.expanded {
                    Text(model.sessions.count.formatted())
                        .font(.system(size: 13, weight: .bold)).frame(width: model.wingWidth)
                } else {
                    let count = model.sessions.count
                    HStack(spacing: 4) {
                        Circle().fill(count > 0 ? palette.accent : palette.muted).frame(width: 4, height: 4)
                        Text(count == 1 ? "1 ativo" : "\(count) ativos")
                            .font(.system(size: 11, weight: .semibold))
                    }.frame(width: model.wingWidth)
                }
            }
            .foregroundStyle(palette.text)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                if model.expanded { Color.clear }
                else {
                    ThemeSurface(theme: model.theme, cornerRadius: 12).allowsHitTesting(false)
                }
            }
            .clipShape(.rect(topLeadingRadius: 12, bottomLeadingRadius: model.expanded ? 0 : 15,
                             bottomTrailingRadius: model.expanded ? 0 : 15, topTrailingRadius: 12))
            .overlay {
                if model.receivingFiles {
                    RoundedRectangle(cornerRadius: 12).strokeBorder(palette.accent, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .environment(\.islandPalette, palette)
        .accessibilityLabel(model.expanded ? "Recolher a Ilha" : "Abrir a Ilha")
        .accessibilityValue(accessibleStatus)
    }

    @ViewBuilder private var leftWing: some View {
        if alarms.ringing {
            alarmStatus("Agora", icon: "bell.fill")
        } else if let date = alarms.date {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                alarmStatus(remainingTime(until: date, now: context.date), icon: "bell")
            }
        } else {
            IslandMark().frame(width: 19, height: 19)
        }
    }

    private func remainingTime(until date: Date, now: Date) -> String {
        let seconds = max(0, Int(ceil(date.timeIntervalSince(now))))
        if seconds >= 3600 { return "\((seconds + 3599) / 3600) h" }
        if seconds >= 60 { return "\((seconds + 59) / 60) min" }
        return "\(seconds) s"
    }

    private func alarmStatus(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(.system(size: 11, weight: .semibold)).monospacedDigit()
            .foregroundStyle(palette.accent)
            .lineLimit(1)
    }

    private var accessibleStatus: String {
        let count = model.sessions.count
        let agents = count == 1 ? "1 agente em execução" : "\(count) agentes em execução"
        if alarms.ringing { return "Alarme tocando · \(agents)" }
        guard let date = alarms.date else { return agents }
        return "Alarme para \(date.formatted(date: .abbreviated, time: .shortened)) · \(agents)"
    }
}

struct IslandView: View {
    @ObservedObject var model: IslandModel
    let select: (IslandTab) -> Void
    let toggle: () -> Void
    let permissions: () -> Void
    let takeKeyboardFocus: () -> Void
    let releaseKeyboardFocus: () -> Void
    let chooseFiles: () -> Void
    @State private var choosingTheme = false
    private var palette: ThemePalette { model.theme.palette }

    var body: some View {
        Group {
            if model.expanded {
                VStack(spacing: 0) {
                    if model.attached {
                        NotchCap(model: model, alarms: model.alarms, toggle: toggle)
                            .frame(width: model.capWidth, height: model.capHeight)
                    }
                    header
                    if model.theme == .tide {
                        HStack(alignment: .top, spacing: 0) {
                            themeNavigation
                            Rectangle().fill(palette.track.opacity(0.65)).frame(width: 1)
                            tabContent
                        }
                    } else {
                        themeNavigation
                        tabContent
                    }
                    if model.tab != .weather {
                        Capsule().fill(palette.muted.opacity(0.4)).frame(width: 82, height: 3)
                            .padding(.bottom, 14).accessibilityHidden(true)
                    }
                }
                .background {
                    ThemeSurface(theme: model.theme, cornerRadius: model.theme.windowRadius).allowsHitTesting(false)
                }
                .overlay(alignment: .topTrailing) {
                    if choosingTheme {
                        themeChooser.padding(.top, model.capHeight + 36).padding(.trailing, 22)
                    }
                }
                .overlay {
                    if model.receivingFiles {
                        RoundedRectangle(cornerRadius: model.theme.windowRadius)
                            .strokeBorder(palette.accent, lineWidth: 2).allowsHitTesting(false)
                    }
                }
                .clipShape(.rect(topLeadingRadius: model.theme.windowRadius, bottomLeadingRadius: 27,
                                 bottomTrailingRadius: 27, topTrailingRadius: model.theme.windowRadius))
            } else {
                NotchCap(model: model, alarms: model.alarms, toggle: toggle)
            }
        }
        .foregroundStyle(palette.text)
        .tint(palette.accent)
        .environment(\.islandPalette, palette)
        .environment(\.colorScheme, model.theme == .porcelain ? .light : .dark)
        .onChange(of: model.expanded) { _, open in if !open { choosingTheme = false } }
        .onChange(of: model.theme) { _, _ in select(model.tab) }
    }

    private var tabContent: some View {
        Group {
            switch model.tab {
            case .agents: agents
            case .files: FilesPanel(tray: model.fileTray, chooseFiles: chooseFiles, collapseForSharing: toggle)
            case .mixer: IslandMixer(mixer: model.mixer, playback: model.playback, external: model.externalMixer)
            case .agenda: AgendaPanel(alarms: model.alarms, takeKeyboardFocus: takeKeyboardFocus,
                                     releaseKeyboardFocus: releaseKeyboardFocus)
            case .weather: WeatherPanel(locations: model.weatherPlaces, takeKeyboardFocus: takeKeyboardFocus,
                                        releaseKeyboardFocus: releaseKeyboardFocus)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var themeNavigation: some View {
        ThemeNavigation(theme: model.theme, selected: model.tab, select: select)
    }

    private var themeChooser: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Tema").font(.system(size: 11, weight: .semibold))
                .foregroundStyle(palette.muted).padding(.horizontal, 7).padding(.bottom, 3)
            ForEach(IslandTheme.allCases) { theme in
                Button {
                    model.theme = theme
                    UserDefaults.standard.set(theme.rawValue, forKey: IslandTheme.preference)
                    choosingTheme = false
                } label: {
                    HStack(spacing: 7) {
                        Circle().fill(theme.palette.accent).frame(width: 7, height: 7)
                        Text(theme.name).font(.system(size: 12))
                        Spacer()
                        if theme == model.theme { Image(systemName: "checkmark").font(.system(size: 10)) }
                    }.padding(.horizontal, 7).frame(height: 24)
                        .background(theme == model.theme ? palette.tab : Color.clear, in: .rect(cornerRadius: 6))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }.padding(8).frame(width: 198)
            .background(palette.shell, in: .rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(palette.muted.opacity(0.25)))
            .shadow(radius: 12, y: 4)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Button(action: toggle) {
                Image(systemName: "chevron.up").font(.system(size: 10, weight: .semibold))
                    .frame(width: 24, height: 24).contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(palette.muted)
                .accessibilityLabel("Recolher").help("Recolher")
            Spacer()
            Text("Neste Mac").font(.system(size: 11)).foregroundStyle(palette.muted)
            Button { choosingTheme.toggle() } label: {
                Image(systemName: "paintpalette").font(.system(size: 12))
                    .frame(width: 20, height: 24).contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(palette.muted)
                .accessibilityLabel("Temas").help("Temas")
            Button(action: permissions) {
                Image(systemName: "gearshape").font(.system(size: 11))
                    .frame(width: 18, height: 24).contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(palette.muted)
                .accessibilityLabel("Permissões").help("Configurar permissões")
            Button { NSApp.terminate(nil) } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .semibold))
                    .frame(width: 16, height: 24).contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(palette.muted)
                .accessibilityLabel("Encerrar Dynamic Island Mac").help("Encerrar Dynamic Island Mac")
        }
        .padding(.horizontal, 22).frame(height: 38)
    }

    private var agents: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                palette.title("Agentes")
                Spacer()
                Text("\(model.sessions.count) em execução").font(.caption).foregroundStyle(palette.muted)
            }
            if model.scanning {
                ProgressView().controlSize(.small)
            } else if model.sessions.isEmpty {
                Text("Nenhum agente em execução.").foregroundStyle(palette.muted).padding(12)
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(AgentDisplayRow.grouped(model.sessions)) { row in
                            if let session = row.session {
                                agentRow(session, depth: row.depth)
                            } else {
                                Label(row.title, systemImage: "person.crop.square")
                                    .font(.system(size: 12, weight: .medium)).foregroundStyle(palette.muted)
                                    .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 12).padding(.vertical, 6)
                                    .accessibilityAddTraits(.isHeader)
                            }
                        }
                    }
                }.frame(maxHeight: 160)
                if let folder = model.sessions.first(where: { $0.folder != nil })?.folder {
                    Button {
                        NSWorkspace.shared.open(URL(fileURLWithPath: folder, isDirectory: true))
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Arquivos do projeto").font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.accent)
                            Text("Abrir pasta no Finder").font(.caption).foregroundStyle(palette.muted)
                        }
                    }.buttonStyle(.plain).padding(.leading, 2).padding(.top, 8)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20).padding(.top, 8)
    }

    private func agentRow(_ session: AgentSession, depth: Int) -> some View {
        HStack(spacing: 8) {
            if depth > 0 {
                Image(systemName: "arrow.turn.down.right")
                    .font(.system(size: 10, weight: .medium)).foregroundStyle(palette.accent)
                    .accessibilityHidden(true)
            } else {
                Circle().fill(.mint).frame(width: 7, height: 7)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(session.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                if let task = session.task, task != session.title, task != session.parentTitle {
                    Text(task).font(.system(size: 11))
                        .foregroundStyle(palette.text).lineLimit(1)
                }
                let kind = depth > 0 ? "Subagente · \(session.agent)" : session.agent
                Text([kind, session.activity, depth > 0 ? nil : session.folder].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 11)).foregroundStyle(palette.muted).lineLimit(1)
            }
            Spacer(minLength: 4)
            Text(session.state).font(.caption).foregroundStyle(.mint)
        }
        .padding(.horizontal, 12).padding(.vertical, 5).frame(minHeight: depth == 0 ? 48 : 40)
        .background(palette.row, in: .rect(cornerRadius: 10))
        .padding(.leading, CGFloat(min(depth, 5)) * 16)
        .help([session.title, session.task == session.title ? nil : session.task,
               session.parentTitle, session.agent, session.activity, session.folder].compactMap { $0 }.joined(separator: "\n"))
    }
}

struct IslandMixer: View {
    @Environment(\.islandPalette) private var palette
    @ObservedObject var mixer: Mixer
    @ObservedObject var playback: Playback
    let external: Bool

    var body: some View {
        VStack(spacing: 12) {
            NowPlayingView(playback: playback, activeAudioApp: mixer.apps.first(where: \.playing))
            HStack {
                Text("Volume por aplicativo").font(.system(size: 17, weight: .bold))
                Spacer()
                AudioOutputPicker()
            }.padding(.top, 3)
            if let error = mixer.discoveryError {
                Text(error).foregroundStyle(palette.muted)
            } else {
                ScrollView {
                    VStack(spacing: 5) {
                        ForEach(mixer.apps) { app in volumeRow(app) }
                        if mixer.apps.isEmpty {
                            Text("Reproduza áudio para ver os controles de volume.")
                                .font(.system(size: 12)).foregroundStyle(palette.muted)
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .islandCard(palette, radius: 10)
                        }
                    }
                }
            }
            if external {
                Text("Feche o Mixer de Som separado para ajustar o volume pelo Dynamic Island Mac.")
                    .font(.system(size: 11)).foregroundStyle(palette.muted)
            }
        }
        .padding(.horizontal, 20).padding(.top, 6).padding(.bottom, 12)
        .task {
            while !Task.isCancelled {
                await playback.refresh()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func volumeRow(_ app: AudioApp) -> some View {
        let level = mixer.levels[app.id] ?? 1
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(app.name).font(.system(size: 13, weight: .semibold)).lineLimit(1).help(app.name)
                Spacer()
                Button {
                    mixer.toggleMute(app)
                } label: {
                    Text(level == 0 ? "Silenciado" : level.formatted(.percent.precision(.fractionLength(0))))
                        .font(.system(size: 11)).frame(minWidth: 74, alignment: .leading)
                        .foregroundStyle(level == 0 ? palette.muted : palette.accent)
                }.buttonStyle(.plain).disabled(external)
                    .accessibilityLabel(level == 0 ? "Restaurar volume de \(app.name)" : "Silenciar \(app.name)")
            }
            GeometryReader { area in
                ZStack(alignment: .leading) {
                    let knobRadius: CGFloat = 6
                    let travel = max(0, area.size.width - knobRadius * 2)
                    Capsule().fill(palette.track).frame(height: 4)
                    Capsule().fill(palette.accent).frame(width: knobRadius + travel * level, height: 4)
                    Circle().fill(palette.accent).frame(width: knobRadius * 2, height: knobRadius * 2)
                        .overlay(Circle().strokeBorder(palette.shell, lineWidth: 1))
                        .offset(x: travel * level)
                }
                .frame(maxHeight: .infinity).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    guard !external, area.size.width > 12 else { return }
                    mixer.setLevel(min(1, max(0, (drag.location.x - 6) / (area.size.width - 12))), for: app)
                })
                .accessibilityLabel("Volume de \(app.name)")
                .accessibilityValue(level.formatted(.percent))
                .accessibilityAdjustableAction { direction in
                    guard !external else { return }
                    switch direction {
                    case .increment: mixer.setLevel(min(1, level + 0.05), for: app)
                    case .decrement: mixer.setLevel(max(0, level - 0.05), for: app)
                    @unknown default: break
                    }
                }
            }.frame(height: 17)
            if let error = mixer.errors[app.id] {
                Text(error).font(.caption).foregroundStyle(.orange)
            }
        }.padding(.horizontal, 13).padding(.vertical, 7)
            .frame(minHeight: 52)
            .islandCard(palette, radius: 10)
    }
}

@main
enum Ilha {
    @MainActor static func main() {
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--verificar-hierarquia") {
            let rows = AgentDisplayRow.grouped(Sessions.scan())
            for row in rows {
                print(String(repeating: "  ", count: row.depth) + row.title + (row.session?.parentID != nil ? " · subagente" : ""))
            }
            return
        }
        if arguments.contains("--listar-sessoes") {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? encoder.encode(Sessions.scan()) { print(String(decoding: data, as: UTF8.self)) }
            return
        }
        if arguments.contains("--verificar-arquivos") {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let fixture = directory.appendingPathComponent("arquivo de teste.txt")
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
                defer { try? FileManager.default.removeItem(at: directory) }
                try Data("Verificação da lista".utf8).write(to: fixture)
                let tray = FileTray()
                guard tray.files.isEmpty, tray.add([fixture, fixture]), tray.files.count == 1 else { exit(1) }
                tray.selected = Set(tray.files)
                tray.remove(tray.selected)
                guard tray.files.isEmpty, tray.selected.isEmpty, FileManager.default.fileExists(atPath: fixture.path) else { exit(1) }
                print("Arquivos: lista inicial vazia, inclusão sem duplicação e remoção preservando o arquivo no disco.")
            } catch { print(error.localizedDescription); exit(1) }
            return
        }
        if arguments.contains("--verificar-prioridade") {
            exit(AlarmPriorityCheck.run())
        }
        if arguments.contains("--verificar-saida") {
            exit(AudioOutputCheck.run())
        }
        if arguments.contains("--verificar-coreaudio") || arguments.contains("--configurar-audio") {
            let onboarding = arguments.contains("--configurar-audio")
            Task { @MainActor in exit(await CoreAudioCheck.run(onboarding: onboarding)) }
            RunLoop.main.run()
            return
        }
        if arguments.contains("--verificar-posicao") {
            guard let screen = IslandPlacement.screen else { exit(1) }
            let compact = IslandPlacement.layout(on: screen, expanded: false, height: 347)
            let expanded = IslandPlacement.layout(on: screen, expanded: true, height: 347)
            print("Recolhida: \(compact.compact); alas: \(compact.wing) pt por lado")
            print("Expandida: \(expanded.body), cabeçalho: \(expanded.cap as Any)")
            if let cap = expanded.cap {
                guard cap.maxY == screen.frame.maxY, cap.maxY == expanded.body.maxY,
                      cap.midX == expanded.body.midX, compact.compact.maxY == cap.maxY,
                      compact.compact.minY == min(cap.minY, screen.visibleFrame.maxY),
                      let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea,
                      cap.minX + compact.wing == left.maxX,
                      cap.maxX - compact.wing == right.minX else { exit(1) }
            } else if compact.compact.maxY > screen.visibleFrame.maxY - 3 { exit(1) }
            return
        }
        if arguments.contains("--verificar-player") {
            do { for result in try Playback.verifyScripts() { print(result) } }
            catch { print("Automação de mídia: \(error)"); exit(1) }
            return
        }
        if arguments.contains("--verificar-clima") || arguments.contains("--verificar-cidade") {
            let query = arguments.firstIndex(of: "--verificar-cidade").flatMap { arguments.dropFirst($0 + 1).first }
            Task {
                do {
                    let place: WeatherPlace
                    if let query {
                        guard let match = try await WeatherPlace.search(query).first else { throw URLError(.resourceUnavailable) }
                        place = match
                    } else { place = .maceio }
                    if let reading = await WeatherObservation.fetch(place: place), let temperature = reading.temp {
                        print("\(place.name) · estação \(reading.icaoId) · \(Int(reading.distance(from: place).rounded())) km · \(temperature) °C · \(reading.description)")
                    } else {
                        let forecast = try await Forecast.fetch(place: place)
                        print("\(place.name) · estimativa Open-Meteo · \(forecast.current.temperature_2m) °C · \(Sky(code: forecast.current.weather_code).rawValue)")
                    }
                    exit(0)
                } catch {
                    FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
                    exit(1)
                }
            }
            RunLoop.main.run()
            return
        }
        let app = NSApplication.shared
        let delegate = IslandDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

private extension Mixer {
    func releaseAudioControls() {
        for app in apps where levels[app.id] != nil { setLevel(1, for: app) }
    }
}
