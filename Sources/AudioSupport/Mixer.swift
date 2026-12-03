import AppKit
import CoreAudio
import Darwin
import SwiftUI

struct AudioApp: Identifiable {
    let id: String
    let name: String
    let icon: NSImage?
    var processes: [AudioObjectID] = []
    var playing = false
}

// Shared XPC helpers can have the same bundle ID across different host apps.
private let responsiblePID: (@convention(c) (pid_t) -> pid_t)? = {
    guard let symbol = dlsym(dlopen(nil, RTLD_LAZY), "responsibility_get_pid_responsible_for_pid") else {
        return nil
    }
    return unsafeBitCast(symbol, to: (@convention(c) (pid_t) -> pid_t).self)
}()

private func responsibleApplication(for pid: pid_t) -> NSRunningApplication? {
    guard let owner = responsiblePID?(pid), owner > 0, owner != pid,
          let app = NSRunningApplication(processIdentifier: owner),
          app.bundleURL?.pathExtension == "app", app.bundleIdentifier != nil else { return nil }
    return app
}

private actor AudioRouteFactory {
    func create(processes: [AudioObjectID], output: AudioObjectID, level: Float,
                meter: AudioRouteMeter?) throws -> AudioRoute {
        try AudioRoute(processes: processes, output: output, level: level, meter: meter)
    }
}

@MainActor
final class Mixer: ObservableObject {
    @Published private(set) var apps: [AudioApp] = []
    @Published private(set) var levels: [String: Double] = [:]
    @Published private(set) var errors: [String: String] = [:]
    @Published private(set) var discoveryError: String?
    @Published private(set) var outputName = "Saída do Mac"
    private var previousLevels: [String: Double] = [:]
    private var routes: [String: AudioRoute] = [:]
    private var attempts: [String: [AudioObjectID]] = [:]
    private var generations: [String: UUID] = [:]
    private let factory = AudioRouteFactory()
    private var output: AudioObjectID = 0
    private let meter: AudioRouteMeter?

    init(meter: AudioRouteMeter? = nil) { self.meter = meter }

    func hasRoute(for app: AudioApp) -> Bool { routes[app.id] != nil }

    func refresh() {
        do {
            let currentOutput = try audioProperty(systemAudio, kAudioHardwarePropertyDefaultOutputDevice, default: AudioObjectID(0))
            let processes = try audioProcesses()
            discoveryError = nil
            if currentOutput != output {
                for route in routes.values { route.close() }
                routes.removeAll()
                attempts.removeAll()
                generations.removeAll()
                output = currentOutput
                outputName = (try? audioProperty(output, kAudioObjectPropertyName,
                                                default: "Saída do Mac" as CFString)).map { $0 as String }
                    ?? "Saída do Mac"
            }

            var discovered: [String: AudioApp] = [:]
            for process in processes {
                guard let pid = try? audioProperty(process, kAudioProcessPropertyPID, default: pid_t(0)),
                      pid > 0, pid != ProcessInfo.processInfo.processIdentifier else { continue }
                let running = NSRunningApplication(processIdentifier: pid)
                let bundle = running?.bundleIdentifier
                    ?? ((try? audioProperty(process, kAudioProcessPropertyBundleID, default: "" as CFString)) as String? ?? "")
                let owner = running?.bundleURL.flatMap { url -> Bundle? in
                    var parent = url.deletingLastPathComponent()
                    while parent.path != "/" {
                        if parent.pathExtension == "app" { return Bundle(url: parent) }
                        parent.deleteLastPathComponent()
                    }
                    return nil
                }
                let host = owner == nil && !bundle.isEmpty && running?.bundleURL?.pathExtension != "app"
                    ? responsibleApplication(for: pid) : nil
                let id = host?.bundleIdentifier ?? owner?.bundleIdentifier
                    ?? (bundle.isEmpty || running?.bundleURL?.pathExtension == "xpc" ? "pid-\(pid)" : bundle)
                var executable = [CChar](repeating: 0, count: 256)
                let executableName = executable.withUnsafeMutableBytes { buffer -> String? in
                    guard proc_name(pid, buffer.baseAddress, UInt32(buffer.count)) > 0 else { return nil }
                    return buffer.baseAddress.map { String(cString: $0.assumingMemoryBound(to: CChar.self)) }
                }
                let name = host?.localizedName ?? owner.flatMap { ($0.object(forInfoDictionaryKey: "CFBundleDisplayName") ?? $0.object(forInfoDictionaryKey: "CFBundleName")) as? String }
                    ?? running?.localizedName ?? (bundle.isEmpty ? executableName ?? "Processo \(pid)" : bundle)
                let icon = host?.icon ?? owner.map { NSWorkspace.shared.icon(forFile: $0.bundlePath) } ?? running?.icon
                var app = discovered[id] ?? AudioApp(id: id, name: name, icon: icon)
                app.processes.append(process)
                app.playing = app.playing || (try? audioProperty(process, kAudioProcessPropertyIsRunningOutput, default: UInt32(0))) == 1
                discovered[id] = app
            }

            apps = discovered.values.filter { $0.playing || levels[$0.id] != nil }.sorted {
                $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
            for id in Array(attempts.keys) where discovered[id] == nil {
                routes.removeValue(forKey: id)?.close()
                attempts.removeValue(forKey: id)
                generations.removeValue(forKey: id)
                errors.removeValue(forKey: id)
            }
            for app in apps where levels[app.id] != nil { apply(app) }
        } catch {
            discoveryError = error.localizedDescription
        }
    }

    func setLevel(_ value: Double, for app: AudioApp) {
        if value >= 1 {
            levels.removeValue(forKey: app.id)
            errors.removeValue(forKey: app.id)
            attempts.removeValue(forKey: app.id)
            generations.removeValue(forKey: app.id)
            routes.removeValue(forKey: app.id)?.close()
        } else {
            levels[app.id] = value
            if errors.removeValue(forKey: app.id) != nil { attempts.removeValue(forKey: app.id) }
            apply(app)
        }
    }

    func toggleMute(_ app: AudioApp) {
        let level = levels[app.id] ?? 1
        if level == 0 {
            setLevel(previousLevels.removeValue(forKey: app.id) ?? 1, for: app)
        } else {
            previousLevels[app.id] = level
            setLevel(0, for: app)
        }
    }

    private func apply(_ app: AudioApp) {
        guard let level = levels[app.id], output != 0 else { return }
        let processes = app.processes.sorted()
        if attempts[app.id] != processes {
            routes.removeValue(forKey: app.id)?.close()
            attempts[app.id] = processes
            let id = app.id
            let generation = UUID()
            generations[id] = generation
            let output = self.output
            Task { [weak self, factory, meter] in
                do {
                    let route = try await factory.create(processes: processes, output: output,
                                                         level: Float(level), meter: meter)
                    guard let self, self.generations[id] == generation,
                          let current = self.levels[id] else {
                        route.close()
                        return
                    }
                    route.setLevel(Float(current))
                    self.routes[id] = route
                    self.errors.removeValue(forKey: id)
                } catch {
                    guard let self, self.generations[id] == generation else { return }
                    self.errors[id] = error.localizedDescription
                    self.levels.removeValue(forKey: id)
                    self.attempts.removeValue(forKey: id)
                }
            }
        }
        routes[app.id]?.setLevel(Float(level))
    }
}
