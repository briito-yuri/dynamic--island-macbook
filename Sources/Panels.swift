import AppKit
import EventKit
import SwiftUI
import UserNotifications
import UniformTypeIdentifiers

@MainActor
final class FileTray: ObservableObject {
    @Published private(set) var files: [URL] = []
    @Published var selected: Set<URL> = []

    @discardableResult
    func add(_ urls: [URL]) -> Bool {
        let incoming = urls.filter(\.isFileURL).map(\.standardizedFileURL)
        guard !incoming.isEmpty else { return false }
        files = Array(Set(files + incoming)).sorted {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }
        return true
    }

    func remove(_ urls: Set<URL>) {
        files.removeAll { urls.contains($0) }
        selected.subtract(urls)
    }
}

struct FilesPanel: View {
    @Environment(\.islandPalette) private var palette
    @ObservedObject var tray: FileTray
    let chooseFiles: () -> Void
    let collapseForSharing: () -> Void
    @State private var query = ""
    @State private var dropping = false

    private var visibleFiles: [URL] {
        tray.files.filter { query.isEmpty || $0.lastPathComponent.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                palette.title(tray.selected.isEmpty ? "Arquivos do projeto" : "Selecionar e compartilhar")
                Spacer()
                Button {
                    if allVisible { tray.selected.subtract(visibleFiles) }
                    else { tray.selected.formUnion(visibleFiles) }
                } label: {
                    Label(allVisible ? "Desmarcar tudo" : "Selecionar tudo", systemImage: allVisible ? "checkmark.square.fill" : "square")
                        .font(.system(size: 12, weight: .bold))
                        .padding(.horizontal, 11).frame(height: 30)
                        .foregroundStyle(palette.accent)
                        .islandControl(palette, radius: 9)
                }.buttonStyle(.plain).disabled(visibleFiles.isEmpty)
            }
            HStack(spacing: 8) {
                TextField("Filtrar arquivos da lista", text: $query)
                    .textFieldStyle(.plain).font(.system(size: 13))
                    .padding(.horizontal, 12).frame(height: 34)
                    .islandControl(palette, radius: 9, subtle: true)
                Button(action: chooseFiles) {
                    Label("Adicionar arquivos", systemImage: "plus")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 11).frame(height: 34)
                        .islandControl(palette)
                }.buttonStyle(.plain)
            }

            ScrollView {
                VStack(spacing: 7) {
                    ForEach(visibleFiles, id: \.self) { url in
                        let checked = tray.selected.contains(url)
                        Button {
                            if checked { tray.selected.remove(url) } else { tray.selected.insert(url) }
                        } label: {
                            HStack(spacing: 8) {
                                Circle().fill(palette.accent).frame(width: 8, height: 8)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(url.lastPathComponent).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                                    Text(url.deletingLastPathComponent().path).font(.system(size: 11))
                                        .foregroundStyle(palette.muted).lineLimit(1).truncationMode(.middle)
                                }
                                Spacer()
                                Label(checked ? "Selecionado" : "Selecionar", systemImage: checked ? "checkmark" : "square")
                                    .font(.system(size: 11)).foregroundStyle(palette.accent)
                                    .labelStyle(.titleAndIcon)
                            }.padding(.horizontal, 12).frame(height: 48)
                                .islandControl(palette, radius: 10, subtle: true)
                                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(palette.accent.opacity(checked ? 0.45 : 0)))
                        }.buttonStyle(.plain).contextMenu {
                            Button("Remover da lista") { tray.remove([url]) }
                            Button("Mostrar no Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                        }
                    }
                    if visibleFiles.isEmpty {
                        Text(tray.files.isEmpty ? "Adicione ou arraste arquivos para cá." : "Nenhum arquivo encontrado.").font(.callout).foregroundStyle(palette.muted)
                            .frame(maxWidth: .infinity, minHeight: 48)
                    }
                }
            }.frame(maxHeight: .infinity)
            selectionBar
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 10)
        .dropDestination(for: URL.self) { urls, _ in tray.add(urls) }
            isTargeted: { dropping = $0 }
        .overlay(RoundedRectangle(cornerRadius: 10)
            .strokeBorder(palette.accent, lineWidth: dropping ? 1 : 0).allowsHitTesting(false))
    }

    private var selectionBar: some View {
        VStack(alignment: .leading, spacing: 9) {
            Rectangle().fill(palette.tab).frame(height: 1)
            Text(tray.selected.isEmpty ? "Nenhum arquivo selecionado" : "\(tray.selected.count) \(tray.selected.count == 1 ? "arquivo selecionado" : "arquivos selecionados")")
                .font(.system(size: 12, weight: .semibold))
            if !tray.selected.isEmpty {
                HStack(spacing: 8) {
                    share("AirDrop", .sendViaAirDrop)
                    share("E-mail", .composeEmail)
                    ShareLink(items: visibleSelection) {
                        actionTitle("Mais opções")
                    }.buttonStyle(.plain)
                    Button { tray.remove(tray.selected) } label: {
                        actionTitle("Remover", icon: "minus.circle")
                    }.buttonStyle(.plain)
                        .help("Remover da lista de compartilhamento")
                }
                .padding(8)
                .frame(maxWidth: .infinity)
                .islandControl(palette, radius: 12, subtle: true)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func actionTitle(_ title: String, icon: String? = nil) -> some View {
        HStack(spacing: 5) {
            if let icon { Image(systemName: icon) }
            Text(title).lineLimit(1).minimumScaleFactor(0.85)
        }
        .font(.system(size: 12, weight: .semibold))
        .frame(maxWidth: .infinity, minHeight: 34)
        .contentShape(Rectangle())
        .islandControl(palette)
    }

    private var allVisible: Bool { !visibleFiles.isEmpty && tray.selected.isSuperset(of: visibleFiles) }
    private var visibleSelection: [URL] { tray.selected.sorted { $0.path < $1.path } }

    private func share(_ title: String, _ service: NSSharingService.Name) -> some View {
        Button {
            let urls = visibleSelection
            guard !urls.isEmpty, let sharing = NSSharingService(named: service) else { return }
            if service == .sendViaAirDrop {
                collapseForSharing()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    sharing.perform(withItems: urls)
                }
            } else {
                sharing.perform(withItems: urls)
            }
        } label: {
            actionTitle(title)
        }.buttonStyle(.plain)
    }
}

struct AgendaPanel: View {
    @Environment(\.islandPalette) private var palette
    @State private var store = EKEventStore()
    @State private var events: [EKEvent] = []
    @State private var calendarStatus = EKEventStore.authorizationStatus(for: .event)
    @State private var readingCalendar = false
    @State private var dayOffset = 0
    @State private var hour = 12
    @State private var minute = 0
    @State private var preset: Int? = 60
    @State private var relativeTime = true
    @State private var delayHours = 0
    @State private var delayMinutes = 2
    @ObservedObject var alarms: Alarms
    let takeKeyboardFocus: () -> Void
    let releaseKeyboardFocus: () -> Void
    @FocusState private var titleFocused: Bool
    @State private var alarmTitle = ""
    @State private var alarmPriority = AlarmPriority.normal
    @State private var askingForNotifications = false
    @State private var scheduling = false
    @State private var editing = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            palette.title("Compromissos e alarmes")
            if editing {
                VStack(spacing: 8) {
                    ScrollView {
                        alarmEditor
                    }.scrollIndicators(.never)
                    alarmEditorActions
                }
                .padding(12)
                .islandCard(palette, radius: 12)
            } else {
            Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "pt_BR"))))
                .font(.system(size: 12)).foregroundStyle(palette.muted)
            if calendarStatus == .fullAccess {
                if events.isEmpty { row("Nenhum compromisso hoje", subtitle: "Calendário", detail: "") }
                ForEach(Array(events.prefix(2)), id: \.eventIdentifier) { event in
                    row(event.title ?? "Compromisso", subtitle: event.calendar.title,
                        detail: event.isAllDay ? "Dia inteiro" : event.startDate.formatted(date: .omitted, time: .shortened))
                }
            } else if readingCalendar {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Aguardando o macOS liberar o Calendário.")
                }.font(.system(size: 11)).foregroundStyle(palette.muted)
            } else {
                HStack {
                    Text("Calendário sem acesso.").foregroundStyle(palette.muted)
                    Button("Abrir Ajustes") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                            NSWorkspace.shared.open(url)
                        }
                    }.buttonStyle(.plain).foregroundStyle(palette.accent)
                }.font(.system(size: 11))
            }
            if let scheduled = alarms.date {
                HStack(spacing: 8) {
                    let time = scheduled.formatted(date: .abbreviated, time: .shortened)
                    row(alarms.details.title,
                        subtitle: alarms.details.priority == .important ? "\(time) · Importante" : time,
                        detail: alarms.delivery == .inApp ? "Enquanto o app estiver aberto" : "Ativo")
                    Button("Cancelar alarme") { alarms.cancel() }.buttonStyle(.plain).foregroundStyle(palette.accent)
                }
            }
            if alarms.ringing {
                Button("\(alarms.ringingTitle ?? "Alarme") · dispensar") { alarms.stopRinging() }
                    .buttonStyle(.plain).foregroundStyle(palette.accent)
            }
            Button("+  Novo alarme") { startAlarmEditor() }
                .buttonStyle(.plain).font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.accent).padding(.horizontal, 10).frame(height: 28)
                .background(palette.tab, in: .rect(cornerRadius: 8))
            }
            if let error { Text(error).font(.caption).foregroundStyle(palette.muted) }
        }.frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20).padding(.top, 8)
            .onChange(of: editing) { _, isEditing in if !isEditing { releaseKeyboardFocus() } }
            .onChange(of: titleFocused) { _, focused in if !focused { releaseKeyboardFocus() } }
            .onDisappear { releaseKeyboardFocus() }
            .task { await loadCalendar() }
            .task { await alarms.refresh() }
            .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in
                calendarStatus = EKEventStore.authorizationStatus(for: .event)
                loadEvents()
            }
    }

    private func loadCalendar() async {
        readingCalendar = calendarStatus == .notDetermined
        if await CalendarAuthorization.prepare(using: store) { loadEvents() }
        calendarStatus = EKEventStore.authorizationStatus(for: .event)
        readingCalendar = false
    }

    private var alarmEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Novo alarme", systemImage: "bell")
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Button("Cancelar") { editing = false; error = nil }.buttonStyle(.plain).foregroundStyle(palette.muted)
            }
            HStack(spacing: 7) {
                ForEach([15, 30, 60], id: \.self) { minutes in
                    Button { preset = minutes; error = nil } label: {
                        Text(minutes == 60 ? "Em 1 hora" : "Em \(minutes) min")
                            .frame(maxWidth: .infinity, minHeight: 28)
                            .background(preset == minutes ? palette.tab : palette.shell, in: .rect(cornerRadius: 7))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                Button { preset = nil; error = nil } label: {
                    Text("Personalizar").frame(maxWidth: .infinity, minHeight: 28)
                        .background(preset == nil ? palette.tab : palette.shell, in: .rect(cornerRadius: 7))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }.font(.system(size: 12, weight: .semibold))

            if preset == nil {
                Picker("Tipo de horário", selection: $relativeTime) {
                    Text("Daqui a…").tag(true)
                    Text("Às…").tag(false)
                }.pickerStyle(.segmented).labelsHidden()
                    .onChange(of: relativeTime) { _, _ in error = nil }
                if relativeTime {
                    HStack(spacing: 18) {
                        Stepper("\(delayHours) h", value: $delayHours, in: 0...72).accessibilityLabel("Horas até o alarme")
                        Stepper("\(delayMinutes) min", value: $delayMinutes, in: 0...59).accessibilityLabel("Minutos até o alarme")
                    }.font(.system(size: 12)).frame(minHeight: 26)
                } else {
                HStack(spacing: 10) {
                    let day = Calendar.current.date(byAdding: .day, value: dayOffset, to: .now) ?? .now
                    Stepper(value: $dayOffset, in: 0...3650) {
                        Text(dayOffset == 0 ? "Hoje" : dayOffset == 1 ? "Amanhã" :
                             day.formatted(.dateTime.day().month(.abbreviated).locale(Locale(identifier: "pt_BR"))))
                    }
                    Spacer()
                    Stepper(value: $hour, in: 0...23) {
                        Text(hour.formatted(.number.precision(.integerLength(2))) + " h")
                            .monospacedDigit()
                    }.accessibilityLabel("Hora")
                    Stepper(value: $minute, in: 0...59) {
                        Text(minute.formatted(.number.precision(.integerLength(2))) + " min")
                            .monospacedDigit()
                    }.accessibilityLabel("Minuto")
                }.font(.system(size: 12)).frame(minHeight: 26)
                }
            }
            HStack(spacing: 12) {
                if preset == nil {
                    TextField("Nome do alarme", text: $alarmTitle)
                        .textFieldStyle(.plain).focused($titleFocused)
                        .font(.system(size: 12))
                        .padding(.horizontal, 9).frame(height: 28)
                        .background(palette.shell, in: .rect(cornerRadius: 7))
                        .onTapGesture { takeKeyboardFocus(); titleFocused = true }
                }
                HStack(spacing: 6) {
                    Text("Prioridade").font(.system(size: 11)).foregroundStyle(palette.muted).fixedSize()
                    Picker("Prioridade", selection: $alarmPriority) {
                        ForEach(AlarmPriority.allCases) { choice in Text(choice.rawValue).tag(choice) }
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 168)
                }
                if preset != nil { Spacer(minLength: 0) }
            }
            if alarmPriority == .important {
                Text(alarms.canNotify && alarms.canInterruptFocus
                     ? "Pode aparecer durante o Não Perturbe se o Foco permitir."
                     : "Para aparecer no Não Perturbe, permita notificações sensíveis ao tempo no macOS.")
                    .font(.system(size: 10)).foregroundStyle(palette.muted)
            }
        }
    }

    private var alarmEditorActions: some View {
        HStack {
            if !alarms.canNotify {
                Button(askingForNotifications ? "Aguardando macOS…" : "Ativar notificações") {
                    askingForNotifications = true
                    Task {
                        let granted = await alarms.requestNotifications()
                        if !granted { error = "Você pode permitir o Dynamic Island Mac em Ajustes do Sistema › Notificações. O alarme já funciona com o app aberto." }
                        askingForNotifications = false
                    }
                }.buttonStyle(.plain).font(.system(size: 11))
                    .foregroundStyle(palette.accent).disabled(askingForNotifications)
            }
            Spacer()
            Button { Task { await schedule() } } label: {
                Text("Agendar").font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 14).frame(height: 30)
                    .background(palette.tab, in: .rect(cornerRadius: 7))
                    .foregroundStyle(palette.accent)
            }.buttonStyle(.plain).disabled(scheduling)
        }
    }

    private func startAlarmEditor() {
        let suggested = Date().addingTimeInterval(3600)
        let calendar = Calendar.current
        hour = calendar.component(.hour, from: suggested)
        minute = calendar.component(.minute, from: suggested)
        dayOffset = calendar.isDateInToday(suggested) ? 0 : 1
        preset = 60
        relativeTime = true
        delayHours = 0
        delayMinutes = 2
        alarmTitle = ""
        alarmPriority = .normal
        error = nil
        editing = true
    }

    private func alarmTime(now: Date = .now) -> Date? {
        if let preset { return now.addingTimeInterval(Double(preset * 60)) }
        if relativeTime {
            let minutes = delayHours * 60 + delayMinutes
            return minutes > 0 ? now.addingTimeInterval(Double(minutes * 60)) : nil
        }
        let calendar = Calendar.current
        guard let day = calendar.date(byAdding: .day, value: dayOffset, to: now),
              let date = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day),
              calendar.isDate(date, inSameDayAs: day), date > now else { return nil }
        return date
    }

    private func row(_ title: String, subtitle: String, detail: String) -> some View {
        HStack(spacing: 10) {
            Circle().fill(palette.accent).frame(width: 7, height: 7)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(subtitle).font(.system(size: 11)).foregroundStyle(palette.muted)
            }
            Spacer()
            Text(detail).font(.system(size: 12)).foregroundStyle(palette.accent)
        }.padding(.horizontal, 12).frame(height: 48)
            .islandCard(palette, radius: 10)
    }

    private func loadEvents() {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return }
        let start = Calendar.current.startOfDay(for: .now)
        guard let end = Calendar.current.date(byAdding: .day, value: 1, to: start) else { return }
        events = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
            .sorted { $0.startDate < $1.startDate }
    }

    private func schedule() async {
        guard !scheduling else { return }
        guard let alarmDate = alarmTime() else {
            error = relativeTime ? "Escolha uma duração maior que zero." : "Esse horário já passou. Escolha Amanhã ou use Daqui a…."
            return
        }
        scheduling = true
        defer { scheduling = false }
        let details = AlarmDetails(title: preset == nil ? alarmTitle : "", priority: alarmPriority)
        await alarms.schedule(at: alarmDate, details: details)
        editing = false
        error = nil
    }
}
