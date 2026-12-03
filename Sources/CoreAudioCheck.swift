import CoreAudio
import Foundation

@MainActor
enum CoreAudioCheck {
    private enum Failure: LocalizedError {
        case check(String)
        var errorDescription: String? {
            switch self { case .check(let message): message }
        }
    }

    static func run(onboarding: Bool = false) async -> Int32 {
        do {
            try await verify(onboarding: onboarding)
            return 0
        } catch {
            FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
            return 1
        }
    }

    private static func verify(onboarding: Bool) async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("ilha-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: file) }
        try fixture(seconds: onboarding ? 55 : 25).write(to: file, options: .atomic)

        let player = Process()
        player.executableURL = URL(fileURLWithPath: "/usr/bin/afplay")
        player.arguments = [file.path]
        try player.run()
        defer {
            if player.isRunning { player.terminate() }
            player.waitUntilExit()
        }

        let meter = AudioRouteMeter()
        let mixer = Mixer(meter: meter)
        var fixtureApp: AudioApp?
        for _ in 0..<30 {
            mixer.refresh()
            fixtureApp = mixer.apps.first { app in
                app.playing && app.processes.count == 1 && app.processes.allSatisfy {
                    (try? audioProperty($0, kAudioProcessPropertyPID, default: pid_t(0))) == player.processIdentifier
                }
            }
            if fixtureApp != nil { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        guard let app = fixtureApp else { throw Failure.check(mixer.discoveryError ?? "O sinal de teste não apareceu no CoreAudio.") }
        let deviceBefore = try audioProperty(systemAudio, kAudioHardwarePropertyDefaultOutputDevice, default: AudioObjectID(0))
        let original = mixer.levels[app.id] ?? 1
        print("Leitura: PID \(player.processIdentifier), saída \(mixer.outputName), nível original \(original).")

        let target = 0.25
        mixer.setLevel(target, for: app)
        defer { mixer.setLevel(original, for: app) }
        for _ in 0..<(onboarding ? 450 : 80) {
            if mixer.hasRoute(for: app) || mixer.errors[app.id] != nil { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        guard mixer.hasRoute(for: app), mixer.levels[app.id] == target else {
            throw Failure.check(mixer.errors[app.id] ?? "A rota de áudio não foi criada.")
        }
        var sample = meter.latest
        for _ in 0..<40 where abs(sample.input) < 0.0001 {
            try await Task.sleep(for: .milliseconds(50))
            sample = meter.latest
        }
        guard abs(sample.input) >= 0.0001, abs(Double(sample.output / sample.input) - target) < 0.005 else {
            throw Failure.check("O CoreAudio abriu a rota, mas não entregou PCM com o ganho solicitado. Confira a permissão de gravação de áudio do sistema.")
        }
        mixer.setLevel(original, for: app)
        let deviceAfter = try audioProperty(systemAudio, kAudioHardwarePropertyDefaultOutputDevice, default: AudioObjectID(0))
        let stillPlaying = try audioProperty(app.processes[0], kAudioProcessPropertyIsRunningOutput, default: UInt32(0))
        guard !mixer.hasRoute(for: app), (mixer.levels[app.id] ?? 1) == original,
              deviceBefore == deviceAfter, stillPlaying == 1, player.isRunning else {
            throw Failure.check("Não foi possível confirmar a restauração da rota original.")
        }
        print(String(format: "PCM real: entrada %.6f, saída %.6f, razão %.3f.", sample.input, sample.output, sample.output / sample.input))
        print("Restauração: nível \(original), rota removida, processo ainda tocando e saída padrão preservada.")
    }

    private static func fixture(seconds: Int) -> Data {
        let rate = 48_000
        let frames = rate * seconds
        let byteCount = UInt32(frames * 2)
        var wave = Data()
        wave.reserveCapacity(Int(byteCount) + 44)
        func tag(_ value: String) { wave.append(contentsOf: value.utf8) }
        func integer<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { wave.append(contentsOf: $0) }
        }
        tag("RIFF"); integer(byteCount + 36); tag("WAVE")
        tag("fmt "); integer(UInt32(16)); integer(UInt16(1)); integer(UInt16(1))
        integer(UInt32(rate)); integer(UInt32(rate * 2)); integer(UInt16(2)); integer(UInt16(16))
        tag("data"); integer(byteCount)
        for frame in 0..<frames {
            integer(Int16(sin(Double(frame) * 2 * Double.pi * 440 / Double(rate)) * 180))
        }
        return wave
    }
}
