import AppKit
import CoreAudio
import Synchronization

struct AudioFailure: LocalizedError {
    let operation: String
    let status: OSStatus

    var errorDescription: String? { "\(operation) (Core Audio: \(status))." }
}

func checkAudio(_ status: OSStatus, _ operation: String) throws {
    if status != noErr { throw AudioFailure(operation: operation, status: status) }
}

func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(
        mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
}

func audioProperty<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                      default initialValue: T) throws -> T {
    var key = address(selector)
    var size = UInt32(MemoryLayout<T>.size)
    var value = initialValue
    let status = withUnsafeMutablePointer(to: &value) {
        AudioObjectGetPropertyData(object, &key, 0, nil, &size, $0)
    }
    try checkAudio(status, "Não foi possível consultar o áudio")
    return value
}

let systemAudio = AudioObjectID(kAudioObjectSystemObject)

func audioProcesses() throws -> [AudioObjectID] {
    var key = address(kAudioHardwarePropertyProcessObjectList)
    var size: UInt32 = 0
    try checkAudio(AudioObjectGetPropertyDataSize(systemAudio, &key, 0, nil, &size),
                   "Não foi possível listar os processos de áudio")
    guard size > 0 else { return [] }
    var values = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.stride)
    let status = values.withUnsafeMutableBytes {
        AudioObjectGetPropertyData(systemAudio, &key, 0, nil, &size, $0.baseAddress!)
    }
    try checkAudio(status, "Não foi possível ler os processos de áudio")
    return Array(values.prefix(Int(size) / MemoryLayout<AudioObjectID>.stride))
}

// Optional measurement of a routed PCM sample for the headless integration check.
final class AudioRouteMeter {
    private let sample = Atomic<UInt64>(0)

    func record(input: Float, output: Float) {
        sample.store((UInt64(input.bitPattern) << 32) | UInt64(output.bitPattern), ordering: .relaxed)
    }

    var latest: (input: Float, output: Float) {
        let bits = sample.load(ordering: .relaxed)
        return (Float(bitPattern: UInt32(bits >> 32)), Float(bitPattern: UInt32(truncatingIfNeeded: bits)))
    }
}

final class AudioRoute: @unchecked Sendable {
    private var tap: AudioObjectID = 0
    private var device: AudioObjectID = 0
    private var io: AudioDeviceIOProcID?
    private let gain = Atomic<Float>(1)
    private let meter: AudioRouteMeter?

    init(processes: [AudioObjectID], output: AudioObjectID, level: Float, meter: AudioRouteMeter? = nil) throws {
        self.meter = meter
        gain.store(level, ordering: .relaxed)
        let description = CATapDescription(stereoMixdownOfProcesses: processes)
        description.name = "Mixer de Som"
        description.isPrivate = true
        description.muteBehavior = .mutedWhenTapped
        do {
            try checkAudio(AudioHardwareCreateProcessTap(description, &tap), "Não foi possível captar o aplicativo")
            let tapUID = try audioProperty(tap, kAudioTapPropertyUID, default: "" as CFString) as String
            let outputUID = try audioProperty(output, kAudioDevicePropertyDeviceUID, default: "" as CFString) as String
            let settings: [String: Any] = [
                kAudioAggregateDeviceNameKey: "Mixer de Som",
                kAudioAggregateDeviceUIDKey: UUID().uuidString,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceMainSubDeviceKey: outputUID,
                kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
                kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: tapUID, kAudioSubTapDriftCompensationKey: true]],
                kAudioAggregateDeviceTapAutoStartKey: true
            ]
            try checkAudio(AudioHardwareCreateAggregateDevice(settings as CFDictionary, &device),
                           "Não foi possível preparar a saída de áudio")
            try checkAudio(AudioDeviceCreateIOProcIDWithBlock(&io, device, nil) {
                [weak self] _, input, _, output, _ in
                self?.render(input, output)
            }, "Não foi possível preparar o mixer")
            try checkAudio(AudioDeviceStart(device, io), "Não foi possível iniciar o mixer")
        } catch {
            close()
            throw error
        }
    }

    func setLevel(_ value: Float) { gain.store(value, ordering: .relaxed) }

    private func render(_ input: UnsafePointer<AudioBufferList>, _ output: UnsafeMutablePointer<AudioBufferList>) {
        let sources = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        let destinations = UnsafeMutableAudioBufferListPointer(output)
        let level = gain.load(ordering: .relaxed)
        for destination in destinations {
            if let data = destination.mData { memset(data, 0, Int(destination.mDataByteSize)) }
        }
        guard level > 0, let firstSource = sources.first else { return }
        let stereoInterleaved = firstSource.mNumberChannels >= 2
        var channel = 0
        for destination in destinations {
            guard let data = destination.mData?.assumingMemoryBound(to: Float.self) else {
                channel += Int(destination.mNumberChannels)
                continue
            }
            let channels = Int(destination.mNumberChannels)
            guard channels > 0 else { continue }
            let frames = Int(destination.mDataByteSize) / (MemoryLayout<Float>.stride * channels)
            for offset in 0..<channels where channel + offset < 2 {
                let sourceChannel = channel + offset
                let index = stereoInterleaved ? 0 : sourceChannel
                guard index < sources.count else { continue }
                let source = sources[index]
                let stride = Int(source.mNumberChannels)
                guard stride > 0, let samples = source.mData?.assumingMemoryBound(to: Float.self) else { continue }
                let sourceFrames = Int(source.mDataByteSize) / (MemoryLayout<Float>.stride * stride)
                for frame in 0..<min(frames, sourceFrames) {
                    let sample = frame * stride + (stereoInterleaved ? sourceChannel : 0)
                    data[frame * channels + offset] = samples[sample] * level
                }
                if let meter, sourceChannel == 0 {
                    for frame in 0..<min(frames, sourceFrames) {
                        let inputSample = samples[frame * stride]
                        if abs(inputSample) > 0.0001 {
                            meter.record(input: inputSample, output: data[frame * channels + offset])
                            break
                        }
                    }
                }
            }
            channel += channels
        }
    }

    func close() {
        if let io {
            AudioDeviceStop(device, io)
            AudioDeviceDestroyIOProcID(device, io)
            self.io = nil
        }
        if device != 0 { AudioHardwareDestroyAggregateDevice(device); device = 0 }
        if tap != 0 { AudioHardwareDestroyProcessTap(tap); tap = 0 }
    }

    deinit { close() }
}
