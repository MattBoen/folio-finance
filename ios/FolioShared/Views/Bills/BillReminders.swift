import SwiftUI
import UserNotifications

/// A heads-up on this phone before bills, subscriptions and card payments are due. Nothing is sent from a server:
/// the phone books the notifications itself from what Folio already found, two months ahead.
@MainActor
final class BillReminders: NSObject, ObservableObject {
    static let shared = BillReminders()

    @Published private(set) var on = false
    /// Turned on here, but notifications are switched off for the app in iPhone Settings.
    @Published private(set) var blocked = false
    @Published var daysBefore = UserDefaults.standard.object(forKey: "billReminderDays") as? Int ?? 1 {
        didSet {
            UserDefaults.standard.set(daysBefore, forKey: "billReminderDays")
            // nothing loaded yet (offline): keep what is booked rather than wiping it
            if !due.isEmpty { Task { await book() } }
        }
    }
    /// Set when a reminder is tapped, so the app opens the bills list.
    @Published var openBills = false

    private var account = "device"
    private var due: [Due] = []
    private var signedIn = 0
    private var booking = 0

    private struct Due { let name: String; let amount: Double; let date: String; let estimated: Bool; let subscription: Bool }

    private var key: String { "billReminders.\(account)" }
    private var center: UNUserNotificationCenter { .current() }

    /// Call once at launch, so a tap on a reminder is heard even when it starts the app.
    func start() { center.delegate = self }

    /// Reads the switch for whoever is signed in.
    private func use(_ auth: AuthManager) {
        account = auth.isDemo ? "demo" : (auth.currentEmail ?? "device")
        on = UserDefaults.standard.bool(forKey: key)
    }

    func set(_ value: Bool, auth: AuthManager) {
        use(auth)
        on = value
        UserDefaults.standard.set(value, forKey: key)
        Task {
            if value { _ = try? await center.requestAuthorization(options: [.alert, .sound]) }
            await refresh(auth)
        }
    }

    /// Pulls the newest bills and books the reminders again. Safe to call often.
    func refresh(_ auth: AuthManager) async {
        use(auth)
        guard on else {
            blocked = false
            booking += 1
            center.removeAllPendingNotificationRequests()
            return
        }
        blocked = await center.notificationSettings().authorizationStatus == .denied
        let session = signedIn
        // Offline keeps what is already booked.
        guard let found: Recurring = try? await auth.withFreshToken(.recurring) else { return }
        var list = upcoming(found)
        #if !PERSONAL
        if let mine: Schedule = try? await auth.withFreshToken(.schedule) { list += typedIn(mine, besides: list) }
        #endif
        guard session == signedIn else { return }  // signed out while this was loading
        due = list
        await book()
    }

    /// Signed out or disconnected: nothing about that account should pop up afterwards.
    func clear() {
        signedIn += 1
        booking += 1
        due = []
        on = false
        openBills = false
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
    }

    // MARK: What's due

    private func step(_ first: Date, _ frequency: String, _ n: Int) -> Date? {
        let calendar = Calendar.current
        switch frequency {
        case "weekly": return calendar.date(byAdding: .day, value: 7 * n, to: first)
        case "biweekly": return calendar.date(byAdding: .day, value: 14 * n, to: first)
        case "semimonthly": return calendar.date(byAdding: .day, value: 15 * n, to: first)
        case "yearly": return calendar.date(byAdding: .year, value: n, to: first)
        default: return calendar.date(byAdding: .month, value: n, to: first)
        }
    }

    private var horizon: Date { Date().addingTimeInterval(62 * 86_400) }

    /// What the next 30 days list (on Folio Desktop that includes card payments), then each bill rolled forward.
    private func upcoming(_ r: Recurring) -> [Due] {
        let hidden = Set((UserDefaults.standard.string(forKey: "hiddenBills") ?? "").split(separator: "|").map(String.init))
        let subscriptions = Set(r.items.filter(\.isSubscription).map(\.id))
        var list = r.upcoming.filter { !hidden.contains($0.id) && $0.kind != "transfer" }.map {
            Due(name: $0.name, amount: $0.amount, date: $0.date, estimated: $0.estimated,
                subscription: $0.kind == "subscription" || subscriptions.contains($0.id))
        }
        for item in r.items where !hidden.contains(item.id) {
            guard let first = parseDay(item.nextDate) else { continue }
            for n in 0..<10 {
                guard let day = step(first, item.frequency, n), day <= horizon else { break }
                list.append(Due(name: item.name, amount: item.amount, date: dayString(day), estimated: item.estimated, subscription: item.isSubscription))
            }
        }
        var seen = Set<String>()
        return list.filter { seen.insert("\($0.date)|\($0.name.lowercased())|\(Int(($0.amount * 100).rounded()))").inserted }
    }

    #if !PERSONAL
    /// Payments typed into Scheduled payments (a bill Folio missed). Money moving into your own bank accounts isn't a bill.
    private func typedIn(_ schedule: Schedule, besides found: [Due]) -> [Due] {
        let banks = Set(schedule.choices.filter { $0.type == "depository" }.map(\.id))
        let calendar = Calendar.current
        return schedule.items.filter { $0.isCustom && !$0.hidden && $0.direction == "out" && !banks.contains($0.toAccountId ?? "") }
            .flatMap { item -> [Due] in
                guard let next = item.nextDate.flatMap(parseDay) else { return [] }
                return (0..<3).compactMap { n in
                    guard var day = calendar.date(byAdding: .month, value: n, to: next) else { return nil }
                    // Day 0 is "the last day of the month".
                    if item.day == 0, let month = calendar.dateInterval(of: .month, for: day), let last = calendar.date(byAdding: .day, value: -1, to: month.end) { day = last }
                    let date = dayString(day)
                    guard day <= horizon, !found.contains(where: { $0.date == date && abs($0.amount - item.amount) < 0.01 }) else { return nil }
                    return Due(name: item.name, amount: item.amount, date: date, estimated: item.estimated, subscription: false)
                }
            }
    }
    #endif

    // MARK: Booking

    /// One notification per due day, at 9 in the morning, however many things fall on it.
    private func book() async {
        booking += 1
        let mine = booking
        center.removeAllPendingNotificationRequests()
        guard on else { return }
        let calendar = Calendar.current
        let hideAmounts = UserDefaults.standard.bool(forKey: "hideAmounts")
        let byDay = Dictionary(grouping: due, by: \.date)
        let when = daysBefore == 0 ? "today" : daysBefore == 1 ? "tomorrow" : "in \(daysBefore) days"
        var booked = 0
        for date in byDay.keys.sorted() {
            guard booked < 48, let list = byDay[date]?.sorted(by: { $0.amount > $1.amount }), let first = list.first,
                  let dueDay = parseDay(date), let early = calendar.date(byAdding: .day, value: -daysBefore, to: dueDay),
                  let at = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: early), at > Date() else { continue }
            let day = dueDay.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
            let content = UNMutableNotificationContent()
            content.sound = .default
            if list.count == 1 {
                content.title = first.subscription ? "\(first.name) renews \(when)" : "\(first.name) is due \(when)"
                content.body = hideAmounts ? "Due \(day)." : "\(first.estimated ? "About " : "")\(money(first.amount, cents: true)) on \(day)."
            } else {
                content.title = "\(list.count) payments due \(when)"
                var names = list.prefix(3).map { hideAmounts ? $0.name : "\($0.name) \(money($0.amount, cents: true))" }.joined(separator: ", ")
                if list.count > 3 { names += " and \(list.count - 3) more" }
                content.body = names
            }
            let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: at)
            guard mine == booking else { return }
            try? await center.add(UNNotificationRequest(identifier: "bill-\(date)", content: content,
                                                        trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
            booked += 1
        }
    }
}

extension BillReminders: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler done: @escaping () -> Void) {
        Task { @MainActor in BillReminders.shared.openBills = true }
        done()
    }
}

/// The switch and "how early" choice, shown in Bills, Settings and setup.
struct BillReminderControls: View {
    @EnvironmentObject private var auth: AuthManager
    @ObservedObject private var reminders = BillReminders.shared
    @Environment(\.openURL) private var openURL

    var body: some View {
        Group {
            Toggle(isOn: Binding(get: { reminders.on }, set: { reminders.set($0, auth: auth) })) {
                Label("Bill reminders", systemImage: "bell.badge")
            }
            if reminders.on {
                HStack {
                    Text("Remind me")
                    Spacer()
                    Picker("Remind me", selection: $reminders.daysBefore) {
                        Text("On the day").tag(0)
                        Text("1 day before").tag(1)
                        Text("3 days before").tag(3)
                    }
                    .pickerStyle(.menu).labelsHidden()
                }
            }
            if reminders.on && reminders.blocked {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Notifications are turned off for this app.").font(.footnote).foregroundStyle(.orange)
                    Button("Open iPhone Settings") {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                    }
                    .font(.footnote.weight(.semibold))
                }
            }
        }
        .animation(.snappy, value: reminders.on)
    }
}

/// Keeps reminders current while the app is open, and opens Bills when one is tapped. Goes on the signed-in root.
struct BillReminderUpkeep: ViewModifier {
    @EnvironmentObject private var auth: AuthManager
    @ObservedObject private var reminders = BillReminders.shared
    @Environment(\.scenePhase) private var phase
    @AppStorage("hideAmounts") private var hideAmounts = false

    func body(content: Content) -> some View {
        content
            .task { await reminders.refresh(auth) }
            .onChange(of: phase) { _, p in if p == .active { Task { await reminders.refresh(auth) } } }
            .onChange(of: hideAmounts) { Task { await reminders.refresh(auth) } }
            .sheet(isPresented: $reminders.openBills) {
                NavigationStack {
                    BillsView()
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { reminders.openBills = false } } }
                }
                .environmentObject(auth)
            }
    }
}
