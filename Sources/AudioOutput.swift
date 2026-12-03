import CoreAudio
import SwiftUI

private struct OutputDevice: Identifiable, Sendable {
    let id: AudioObjectID
    let name: String
}

private struct OutputSnapshot: Sendable {
    let devices: [OutputDevice]
    let selected: AudioObjectID
    let volume: Double?
}

private enum OutputHardware {
    struct Control {
        let element: AudioObjectPropertyElement
        let level: Float32
    }

    static func snapshot() throws -> OutputSnapshot {
        let selected = try audioProperty(systemAudio, kAudioHardwarePropertyDefaultOutputDevice, default: AudioObjectID(0))
        let devices = try deviceIDs().compactMap { id -> OutputDevice? in
            guard outputChannels(id) > 0,
                  (try? audioProperty(id, kAudioDevicePropertyTransportType, default: UInt32(0))) != kAudioDeviceTransportTypeVirtual,
                  (try? audioProperty(id, kAudioDevicePropertyIsHidden, default: UInt32(0))) != 1,
                  (try? audioProperty(id, kAudioDevicePropertyDeviceIsAlive, default: UInt32(0))) == 1,
                  let name = try? audioProperty(id, kAudioObjectPropertyName, default: "" as CFString) as String,
                  !name.isEmpty else { return nil }
            return OutputDevice(id: id, name: name)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let volume = devices.contains(where: { $0.id == selected })
            ? controls(selected).map { Double($0.level) }.max() : nil
        return OutputSnapshot(devices: devices, selected: selected, volume: volume)
    }

    static func select(_ id: AudioObjectID) throws {
        guard outputChannels(id) > 0 else {
            throw AudioFailure(operation: "A saída selecionada foi desconectada", status: kAudioHardwareBadDeviceError)
        }
        var key = address(kAudioHardwarePropertyDefaultOutputDevice)
        var device = id
        try checkAudio(AudioObjectSetPropertyData(systemAudio, &key, 0, nil,
                                                  UInt32(MemoryLayout<AudioObjectID>.size), &device),
                       "Não foi possível trocar a saída de áudio")
    }

    static func controls(_ id: AudioObjectID) -> [Control] {
        if let main = control(id, element: kAudioObjectPropertyElementMain) { return [main] }
        let count = outputChannels(id)
        guard count > 0 else { return [] }
        return (1...count).compactMap { control(id, element: UInt32($0)) }
    }

    static func setVolume(_ level: Double, on id: AudioObjectID) throws {
        let previous = controls(id)
        guard let maximum = previous.map(\.level).max() else {
            throw AudioFailure(operation: "A saída gerencia o próprio volume", status: kAudioHardwareUnknownPropertyError)
        }
        let target = Float32(min(1, max(0, level)))
        do {
            for control in previous {
                let channelLevel = maximum > 0 ? target * control.level / maximum : target
                try write(channelLevel, element: control.element, on: id)
            }
        } catch {
            try? restore(previous, on: id)
            throw error
        }
    }

    static func restore(_ controls: [Control], on id: AudioObjectID) throws {
        var firstError: Error?
        for control in controls {
            do { try write(control.level, element: control.element, on: id) }
            catch { if firstError == nil { firstError = error } }
        }
        if let firstError { throw firstError }
    }

    private static func deviceIDs() throws -> [AudioObjectID] {
        var key = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        try checkAudio(AudioObjectGetPropertyDataSize(systemAudio, &key, 0, nil, &size),
                       "Não foi possível consultar as saídas de áudio")
        guard size > 0 else { return [] }
        var devices = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.stride)
        let result = devices.withUnsafeMutableBytes {
            AudioObjectGetPropertyData(systemAudio, &key, 0, nil, &size, $0.baseAddress!)
        }
        try checkAudio(result, "Não foi possível listar as saídas de áudio")
        return Array(devices.prefix(Int(size) / MemoryLayout<AudioObjectID>.stride))
    }

    private static func outputChannels(_ id: AudioObjectID) -> Int {
        var key = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration,
                                              mScope: kAudioDevicePropertyScopeOutput,
                                              mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard id != 0, AudioObjectGetPropertyDataSize(id, &key, 0, nil, &size) == noErr,
              size >= UInt32(MemoryLayout<AudioBufferList>.size) else { return 0 }
        let bytes = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { bytes.deallocate() }
        guard AudioObjectGetPropertyData(id, &key, 0, nil, &size, bytes) == noErr else { return 0 }
        let audio = UnsafeMutableAudioBufferListPointer(bytes.assumingMemoryBound(to: AudioBufferList.self))
        return audio.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private static func control(_ id: AudioObjectID, element: AudioObjectPropertyElement) -> Control? {
        var key = volumeAddress(element)
        var writable = DarwinBoolean(false)
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectIsPropertySettable(id, &key, &writable) == noErr, writable.boolValue,
              AudioObjectGetPropertyData(id, &key, 0, nil, &size, &value) == noErr, value.isFinite else { return nil }
        return Control(element: element, level: value)
    }

    private static func write(_ level: Float32, element: AudioObjectPropertyElement, on id: AudioObjectID) throws {
        var key = volumeAddress(element)
        var value = level
        try checkAudio(AudioObjectSetPropertyData(id, &key, 0, nil, UInt32(MemoryLayout<Float32>.size), &value),
                       "Não foi possível ajustar o volume da saída")
    }

    private static func volumeAddress(_ element: AudioObjectPropertyElement) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar,
                                   mScope: kAudioDevicePropertyScopeOutput, mElement: element)
    }
}

private actor OutputReader {
    func snapshot() throws -> OutputSnapshot { try OutputHardware.snapshot() }

    func choose(_ id: AudioObjectID) throws -> OutputSnapshot {
        try OutputHardware.select(id)
        return try OutputHardware.snapshot()
    }

    func adjust(_ level: Double, device: AudioObjectID) throws -> OutputSnapshot {
        // A device can disappear or be switched in System Settings while dragging.
        let selected = try audioProperty(systemAudio, kAudioHardwarePropertyDefaultOutputDevice, default: AudioObjectID(0))
        if selected == device { try OutputHardware.setVolume(level, on: device) }
        return try OutputHardware.snapshot()
    }
}

@MainActor
private final class AudioOutputs: ObservableObject {
    @Published private(set) var snapshot: OutputSnapshot?
    @Published private(set) var error: String?
    @Published private(set) var changing = false

    private let reader = OutputReader()
    private var adjustment: Task<Void, Never>?

    func refresh() async {
        guard !changing, adjustment == nil else { return }
        do {
            let result = try await reader.snapshot()
            guard !changing, adjustment == nil else { return }
            snapshot = result
        } catch {
            self.error = error.localizedDescription
        }
    }

    func select(_ device: OutputDevice) {
        guard !changing, snapshot?.selected != device.id else { return }
        adjustment?.cancel()
        adjustment = nil
        changing = true
        error = nil
        Task {
            defer { changing = false }
            do { snapshot = try await reader.choose(device.id) }
            catch { self.error = error.localizedDescription }
        }
    }

    func setVolume(_ value: Double) {
        guard !changing, let current = snapshot else { return }
        adjustment?.cancel()
        snapshot = OutputSnapshot(devices: current.devices, selected: current.selected, volume: value)
        adjustment = Task {
            do {
                try await Task.sleep(for: .milliseconds(85))
                let result = try await reader.adjust(value, device: current.selected)
                guard !Task.isCancelled else { return }
                snapshot = result
                error = nil
                adjustment = nil
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
                adjustment = nil
                await refresh()
            }
        }
    }
}

struct AudioOutputPicker: View {
    @Environment(\.islandPalette) private var palette
    @StateObject private var outputs = AudioOutputs()
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .trailing, spacing: 7) {
            Button { expanded.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "speaker.wave.2")
                    Text(currentName).lineLimit(1).truncationMode(.tail)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8, weight: .semibold))
                }.font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 9).frame(height: 26)
                    .contentShape(Rectangle())
                    .islandControl(palette)
            }.buttonStyle(.plain).accessibilityLabel("Saída de áudio").accessibilityValue(currentName)
            if expanded { devices }
        }.task {
            while !Task.isCancelled {
                await outputs.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var currentName: String {
        guard let snapshot = outputs.snapshot else { return "Saída de áudio" }
        return snapshot.devices.first { $0.id == snapshot.selected }?.name ?? "Saída de áudio"
    }

    private var devices: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Saída de áudio").font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.muted)
            if let snapshot = outputs.snapshot, !snapshot.devices.isEmpty {
                ScrollView {
                    VStack(spacing: 3) {
                        ForEach(snapshot.devices) { device in
                            Button { outputs.select(device) } label: {
                                HStack {
                                    Text(device.name).lineLimit(1)
                                    Spacer(minLength: 6)
                                    if snapshot.selected == device.id {
                                        Image(systemName: "checkmark").foregroundStyle(palette.accent)
                                    }
                                }.padding(.horizontal, 7).frame(height: 22)
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain).disabled(outputs.changing)
                        }
                    }
                }.frame(height: min(76, CGFloat(snapshot.devices.count) * 25))
                if let volume = snapshot.volume {
                    HStack(spacing: 8) {
                        Image(systemName: "speaker.wave.1").foregroundStyle(palette.muted)
                        Slider(value: Binding(get: { outputs.snapshot?.volume ?? volume },
                                              set: { outputs.setVolume($0) }), in: 0...1) {
                            Text("Volume da saída")
                        }.labelsHidden().controlSize(.small).disabled(outputs.changing)
                        Text(volume.formatted(.percent.precision(.fractionLength(0))))
                            .monospacedDigit().foregroundStyle(palette.muted)
                            .frame(width: 34, alignment: .trailing)
                    }
                } else {
                    Text("Ajuste o volume no próprio dispositivo.").foregroundStyle(palette.muted)
                }
            } else {
                Text("Nenhuma saída disponível.").foregroundStyle(palette.muted)
            }
            if let error = outputs.error { Text(error).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
        }.font(.system(size: 11)).padding(8).frame(width: 236, alignment: .leading)
            .islandControl(palette, radius: 9, subtle: true)
    }
}

enum AudioOutputCheck {
    static func run() -> Int32 {
        do {
            let state = try OutputHardware.snapshot()
            guard let selected = state.devices.first(where: { $0.id == state.selected }) else {
                throw AudioFailure(operation: "O CoreAudio não retornou a saída padrão", status: kAudioHardwareBadDeviceError)
            }
            print("Saídas reais: \(state.devices.map(\.name).joined(separator: " · "))")
            // Validate the property write without changing the user's routing.
            try OutputHardware.select(selected.id)
            guard try OutputHardware.snapshot().selected == selected.id else {
                throw AudioFailure(operation: "O CoreAudio não confirmou a saída padrão", status: kAudioHardwareBadDeviceError)
            }
            print("Seleção confirmada: \(selected.name).")
            let original = OutputHardware.controls(selected.id)
            guard let maximum = original.map(\.level).max(), maximum > 0 else {
                print("Volume da saída preservado: dispositivo sem controle gravável ou já mudo.")
                return 0
            }
            // Only attenuate briefly, and restore each original channel independently.
            let trial = Double(maximum) * 0.85
            do {
                try OutputHardware.setVolume(trial, on: selected.id)
                let changed = OutputHardware.controls(selected.id).map { Double($0.level) }.max()
                var valid = changed.map { abs($0 - trial) < 0.05 && $0 < Double(maximum) } ?? false
                try OutputHardware.restore(original, on: selected.id)
                let restored = OutputHardware.controls(selected.id)
                valid = valid && original.count == restored.count && zip(original, restored).allSatisfy {
                    $0.element == $1.element && abs($0.level - $1.level) < 0.002
                }
                guard valid else {
                    throw AudioFailure(operation: "O dispositivo não confirmou alteração e restauração do volume", status: kAudioHardwareUnspecifiedError)
                }
                let percent = FloatingPointFormatStyle<Double>.Percent().precision(.fractionLength(0))
                print("Volume físico: \(Double(maximum).formatted(percent)) → \(changed!.formatted(percent)) → \(Double(maximum).formatted(percent)); canais restaurados.")
            } catch {
                try? OutputHardware.restore(original, on: selected.id)
                throw error
            }
            return 0
        } catch {
            FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
            return 1
        }
    }
}
