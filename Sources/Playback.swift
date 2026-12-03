import AppKit
import SwiftUI

enum Player: String, CaseIterable, Sendable {
    case music = "com.apple.Music"
    case spotify = "com.spotify.client"

    var name: String { self == .music ? "Música" : "Spotify" }
}

private struct MediaSnapshot: Sendable {
    let player: Player
    let playing: Bool
    let id: String
    let title: String
    let artist: String
    let album: String
    let artworkURL: URL?
    let artworkData: Data?
}

enum Transport: String, Sendable {
    case previous = "previous track"
    case toggle = "playpause"
    case next = "next track"
}

private enum MediaAutomation {
    enum Failure: Error {
        case denied, unavailable
    }

    static func read(_ player: Player, cachedID: String) throws -> MediaSnapshot? {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let artwork = directory.appendingPathComponent("cover")
        let identity = player == .music ? "persistent ID of songRef" : "id of songRef"
        let cover = player == .spotify ? """
            try
                set coverURL to artwork url of songRef
            end try
            """ : """
            if trackID is not cachedID then
                try
                    set coverBytes to raw data of artwork 1 of songRef
                    set outputFile to open for access (POSIX file artworkPath) with write permission
                    try
                        write coverBytes to outputFile
                    end try
                    close access outputFile
                end try
            end if
            """
        let script = """
            on run {cachedID, artworkPath}
                if application id "\(player.rawValue)" is not running then return ""
                with timeout of 5 seconds
                tell application id "\(player.rawValue)"
                    set currentState to player state
                    if currentState is stopped then return ""
                    try
                        set songRef to current track
                        set trackID to \(identity)
                        set trackTitle to name of songRef
                        set trackArtist to artist of songRef
                        set trackAlbum to album of songRef
                    on error errorText number errorCode
                        if errorCode is -1743 then error errorText number errorCode
                        return ""
                    end try
                    set coverURL to ""
                    \(cover)
                    set statusText to "paused"
                    if currentState is playing then set statusText to "playing"
                    return statusText & (ASCII character 31) & trackID & (ASCII character 31) & trackTitle & (ASCII character 31) & trackArtist & (ASCII character 31) & trackAlbum & (ASCII character 31) & coverURL
                end tell
                end timeout
            end run
            """
        let output = try run(script, arguments: [cachedID, artwork.path])
        if output.isEmpty { return nil }
        let fields = output.components(separatedBy: "\u{001F}")
        guard fields.count == 6 else { throw Failure.unavailable }
        let url = URL(string: fields[5]).flatMap { $0.scheme == "https" ? $0 : nil }
        return MediaSnapshot(player: player, playing: fields[0] == "playing", id: fields[1],
                             title: fields[2], artist: fields[3], album: fields[4],
                             artworkURL: url, artworkData: try? Data(contentsOf: artwork))
    }

    static func send(_ transport: Transport, to player: Player) throws {
        _ = try run("""
            if application id "\(player.rawValue)" is running then
                with timeout of 5 seconds
                    tell application id "\(player.rawValue)" to \(transport.rawValue)
                end timeout
            end if
            """)
    }

    private static func run(_ script: String, arguments: [String] = []) throws -> String {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script] + arguments
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let result = String(decoding: data, as: UTF8.self)
        guard process.terminationStatus == 0 else {
            throw result.contains("(-1743)") ? Failure.denied : Failure.unavailable
        }
        return result.hasSuffix("\n") ? String(result.dropLast()) : result
    }
}

@MainActor
final class Playback: ObservableObject {
    @Published private(set) fileprivate var track: MediaSnapshot?
    @Published private(set) var artwork: NSImage?
    @Published private(set) var message = "Abra o Música ou o Spotify e reproduza uma faixa."
    @Published private(set) var sending = false
    private var denied: Set<Player> = []
    private var refreshing = false

    func refresh(retry: Bool = false) async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        if retry { denied.removeAll() }

        let players = Player.allCases.filter { player in
            !NSRunningApplication.runningApplications(withBundleIdentifier: player.rawValue).isEmpty
        }
        let previous = track
        var selected: MediaSnapshot?
        for player in players where !denied.contains(player) {
            do {
                let cachedID = previous?.player == player ? previous?.id ?? "" : ""
                let result = try await Task.detached(priority: .utility) {
                    try MediaAutomation.read(player, cachedID: cachedID)
                }.value
                guard !Task.isCancelled else { return }
                if let result, selected == nil || result.playing { selected = result }
            } catch MediaAutomation.Failure.denied {
                denied.insert(player)
            } catch { continue }
            if selected?.playing == true { break }
        }
        if let selected {
            if previous?.player != selected.player || previous?.id != selected.id {
                artwork = nil
            }
            if let data = selected.artworkData { artwork = NSImage(data: data) }
            track = selected
        } else {
            track = nil
            artwork = nil
            message = players.contains(where: denied.contains)
                ? "Autorize o controle em Ajustes do Sistema › Privacidade e Segurança › Automação."
                : players.isEmpty ? "Abra o Música ou o Spotify e reproduza uma faixa." : "Nenhuma faixa disponível no player."
        }
    }

    func control(_ transport: Transport) async {
        guard let player = track?.player, !sending else { return }
        sending = true
        defer { sending = false }
        do {
            try await Task.detached(priority: .userInitiated) { try MediaAutomation.send(transport, to: player) }.value
        } catch MediaAutomation.Failure.denied {
            denied.insert(player)
        } catch {
            message = "O player não respondeu ao comando."
            return
        }
        await refresh()
    }

    static func requestRunningPlayers() async -> [String] {
        let players = Player.allCases.filter { player in
            !NSRunningApplication.runningApplications(withBundleIdentifier: player.rawValue).isEmpty
        }
        return await Task.detached(priority: .utility) {
            players.compactMap { player in
                do {
                    _ = try MediaAutomation.read(player, cachedID: "")
                    return nil
                } catch MediaAutomation.Failure.denied {
                    return "Permita o controle de \(player.name) em Ajustes do Sistema › Privacidade e Segurança › Automação."
                } catch { return nil }
            }
        }.value
    }

    static func verifyScripts() throws -> [String] {
        try Player.allCases.map { player in
            let result = try MediaAutomation.read(player, cachedID: "")
            return "\(player.name): \(result == nil ? "script executado, sem faixa" : "faixa detectada")"
        }
    }
}

struct NowPlayingView: View {
    @Environment(\.islandPalette) private var palette
    @ObservedObject var playback: Playback
    let activeAudioApp: AudioApp?

    private var reportedTrack: MediaSnapshot? {
        guard playback.track?.playing == true || activeAudioApp == nil else { return nil }
        return playback.track
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Tocando agora").font(.headline)
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11).fill(.purple.opacity(0.18))
                    Image(systemName: "music.note").font(.title2).foregroundStyle(.purple)
                    if let track = reportedTrack {
                        if let artwork = playback.artwork {
                            Image(nsImage: artwork).resizable().scaledToFill()
                        } else if let url = track.artworkURL {
                            AsyncImage(url: url) { image in image.resizable().scaledToFill() } placeholder: { Color.clear }
                        }
                    } else if let icon = activeAudioApp?.icon {
                        Image(nsImage: icon).resizable().scaledToFit().padding(16)
                    }
                }
                .frame(width: 82, height: 82)
                .clipShape(.rect(cornerRadius: 11))
                .accessibilityHidden(true)
                if let track = reportedTrack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(track.title).font(.system(size: 14, weight: .semibold)).lineLimit(1).help(track.title)
                        Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        Text(track.album.isEmpty ? track.player.name : "\(track.album) · \(track.player.name)")
                            .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 2)
                    HStack(spacing: 4) {
                        control(.previous, icon: "backward.end.fill", label: "Faixa anterior")
                        control(.toggle, icon: track.playing ? "pause.fill" : "play.fill",
                                label: track.playing ? "Pausar" : "Retomar")
                        control(.next, icon: "forward.end.fill", label: "Próxima faixa")
                    }.disabled(playback.sending)
                } else if let activeAudioApp {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(activeAudioApp.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        Text("Reproduzindo áudio").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(playback.message).font(.callout).foregroundStyle(.secondary)
                        Button("Atualizar") { Task { await playback.refresh(retry: true) } }
                            .buttonStyle(.plain).foregroundStyle(.purple)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .islandCard(palette, radius: 13, outlined: true)
    }

    private func control(_ action: Transport, icon: String, label: String) -> some View {
        Button {
            Task { await playback.control(action) }
        } label: {
            Image(systemName: icon).font(.system(size: 13, weight: .semibold))
                .frame(width: 32, height: 34)
                .background(.white.opacity(action == .toggle ? 0.14 : 0), in: Capsule())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label).accessibilityLabel(label)
    }
}
