import AppKit
import SwiftUI
import UserNotifications

enum AlarmPriority: String, CaseIterable, Identifiable {
    case normal = "Normal"
    case important = "Importante"

    var id: Self { self }
    var interruptionLevel: UNNotificationInterruptionLevel {
        self == .important ? .timeSensitive : .active
    }
}

struct AlarmDetails: Equatable {
    let title: String
    let priority: AlarmPriority

    init(title: String = "", priority: AlarmPriority = .normal) {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.title = clean.isEmpty ? "Alarme" : String(clean.prefix(100))
        self.priority = priority
    }

    func notification() -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = title
        content.sound = .default
        content.interruptionLevel = priority.interruptionLevel
        return content
    }
}

enum AlarmPriorityCheck {
    static func run() -> Int32 {
        let regular = AlarmDetails().notification()
        let named = AlarmDetails(title: "  Desligar o cuscuz  ", priority: .important).notification()
        guard regular.title == "Alarme", regular.interruptionLevel == .active,
              named.title == "Desligar o cuscuz", named.interruptionLevel == .timeSensitive else { return 1 }
        print("Payload de alarme verificado: Desligar o cuscuz · Importante (timeSensitive).")
        return 0
    }
}

@MainActor
final class Alarms: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    enum Delivery: String {
        case inApp, system
    }

    @Published private(set) var date: Date?
    @Published private(set) var delivery: Delivery?
    @Published private(set) var ringing = false
    @Published private(set) var ringingTitle: String?
    @Published private(set) var canNotify = false
    @Published private(set) var canInterruptFocus = false
    @Published private(set) var details = AlarmDetails()

    private let center = UNUserNotificationCenter.current()
    private let defaults = UserDefaults.standard
    private var timer: Timer?
    private var sound: NSSound?
    private static let identifier = "ilha.alarme"

    override init() {
        super.init()
        center.delegate = self
    }

    private func updateAuthorization() async {
        let settings = await center.notificationSettings()
        canNotify = [.authorized, .provisional].contains(settings.authorizationStatus)
        canInterruptFocus = settings.timeSensitiveSetting == .enabled
    }

    func refresh() async {
        await updateAuthorization()
        if date == nil, let stored = defaults.object(forKey: "ilha.alarm.date") as? Date {
            date = stored
            details = AlarmDetails(title: defaults.string(forKey: "ilha.alarm.title") ?? "",
                                   priority: AlarmPriority(rawValue: defaults.string(forKey: "ilha.alarm.priority") ?? "") ?? .normal)
            delivery = Delivery(rawValue: defaults.string(forKey: "ilha.alarm.delivery") ?? "") ?? .inApp
            if delivery == .inApp { startTimer(at: stored, playsAudio: true) }
            else if stored <= .now { clearStored() }
            else { startTimer(at: stored, playsAudio: false) }
        } else if date == nil {
            let pending = await center.pendingNotificationRequests()
            if let request = pending.first(where: { $0.identifier == Self.identifier }),
               let trigger = request.trigger as? UNTimeIntervalNotificationTrigger,
               let next = trigger.nextTriggerDate(), next > .now {
                let priority: AlarmPriority = request.content.interruptionLevel == .timeSensitive ? .important : .normal
                store(next, delivery: .system, details: AlarmDetails(title: request.content.title, priority: priority))
                startTimer(at: next, playsAudio: false)
            }
        } else if delivery == .system, let date, date <= .now {
            clearStored()
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        await MainActor.run { if delivery == .system { clearStored() } }
        return [.banner, .sound]
    }

    func requestNotifications() async -> Bool {
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
        await refresh()
        return canNotify
    }

    func schedule(at date: Date, details: AlarmDetails) async {
        cancel()
        await updateAuthorization()
        if canNotify, date > .now {
            let content = details.notification()
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, date.timeIntervalSinceNow), repeats: false)
            if (try? await center.add(UNNotificationRequest(identifier: Self.identifier, content: content, trigger: trigger))) != nil {
                store(date, delivery: .system, details: details)
                startTimer(at: date, playsAudio: false)
                return
            }
        }
        store(date, delivery: .inApp, details: details)
        startTimer(at: date, playsAudio: true)
    }

    func cancel() {
        timer?.invalidate()
        timer = nil
        center.removePendingNotificationRequests(withIdentifiers: [Self.identifier])
        stopRinging()
        clearStored()
    }

    func stopRinging() {
        sound?.stop()
        sound = nil
        ringing = false
        ringingTitle = nil
    }

    private func store(_ date: Date, delivery: Delivery, details: AlarmDetails) {
        self.date = date
        self.delivery = delivery
        self.details = details
        defaults.set(details.title, forKey: "ilha.alarm.title")
        defaults.set(details.priority.rawValue, forKey: "ilha.alarm.priority")
        defaults.set(date, forKey: "ilha.alarm.date")
        defaults.set(delivery.rawValue, forKey: "ilha.alarm.delivery")
    }

    private func clearStored() {
        date = nil
        delivery = nil
        details = AlarmDetails()
        defaults.removeObject(forKey: "ilha.alarm.title")
        defaults.removeObject(forKey: "ilha.alarm.priority")
        defaults.removeObject(forKey: "ilha.alarm.date")
        defaults.removeObject(forKey: "ilha.alarm.delivery")
    }

    private func startTimer(at date: Date, playsAudio: Bool) {
        timer?.invalidate()
        let timer = Timer(fire: max(date, .now), interval: 0, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.date == date else { return }
                if playsAudio { self.ring() }
                else { self.clearStored() }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func ring() {
        timer = nil
        ringingTitle = details.title
        clearStored()
        ringing = true
        sound = NSSound(named: "Glass")
        if sound?.play() != true { NSSound.beep() }
    }
}
