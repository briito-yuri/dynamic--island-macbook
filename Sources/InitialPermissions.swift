import EventKit
import Foundation

@MainActor
enum CalendarAuthorization {
    private static var pending: Task<Bool, Never>?

    static func prepare(using store: EKEventStore) async -> Bool {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: return true
        case .notDetermined:
            if let pending { return await pending.value }
            let request = Task { @MainActor in
                (try? await store.requestFullAccessToEvents()) == true
            }
            pending = request
            defer { pending = nil }
            return await request.value
        default: return false
        }
    }
}

enum InitialPermissions {
    @MainActor static func configure(alarms: Alarms, locations: WeatherPlaces) async -> [String] {
        var issues: [String] = []
        if !(await CalendarAuthorization.prepare(using: EKEventStore())) {
            issues.append("Calendário: revise o acesso em Ajustes do Sistema › Privacidade e Segurança › Calendários.")
        }
        if !(await alarms.requestNotifications()) {
            issues.append("Notificações: revise o acesso em Ajustes do Sistema › Notificações. Alarmes também podem tocar com o app aberto.")
        }
        if !(await locations.requestLocationPermission()) {
            issues.append("Localização: revise o acesso em Ajustes do Sistema › Privacidade e Segurança › Serviços de Localização. Você também pode escolher uma cidade.")
        }
        let executable = Bundle.main.executableURL
        let audio = await Task.detached(priority: .userInitiated) {
            guard let executable else { return false }
            let test = Process()
            test.executableURL = executable
            test.arguments = ["--configurar-audio"]
            test.standardOutput = FileHandle.nullDevice
            test.standardError = FileHandle.nullDevice
            guard (try? test.run()) != nil else { return false }
            test.waitUntilExit()
            return test.terminationStatus == 0
        }.value
        if !audio {
            issues.append("Áudio do sistema: permita o Dynamic Island Mac em Ajustes do Sistema › Privacidade e Segurança › Gravação de Tela e Áudio do Sistema, depois reabra o app.")
        }
        issues += await Playback.requestRunningPlayers()
        return issues
    }
}

import SwiftUI

struct PermissionSetupView: View {
    let configure: () async -> [String]
    let close: () -> Void
    @State private var working = false
    @State private var outcome: [String]?

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("Permissões do app").font(.title2.bold())
            Text("Configure áudio do sistema, Calendário, notificações e localização. Para configurar a integração com Música ou Spotify agora, abra os players que você usa antes de continuar.")
                .foregroundStyle(.secondary)
            if let outcome {
                if outcome.isEmpty {
                    Text("Configuração concluída.").font(.callout)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 7) {
                            ForEach(outcome, id: \.self) { Text($0).font(.caption) }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            Spacer(minLength: 0)
            HStack {
                if working { ProgressView().controlSize(.small) }
                Spacer()
                Button(outcome == nil ? "Agora não" : "Concluir", action: close).disabled(working)
                Button("Configurar acessos") {
                    working = true
                    Task {
                        outcome = await configure()
                        working = false
                    }
                }.buttonStyle(.borderedProminent).disabled(working)
            }
        }.padding(20).frame(minWidth: 400, minHeight: 248, alignment: .topLeading)
    }
}
