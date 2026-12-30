import EventKit
import Foundation

struct CalendarSource: Identifiable {
    let id: String
    let title: String
    let type: EKEntityType
}

struct CalendarImport {
    let key: String
    let source: String
    let sourceID: String
    let date: Date
    let title: String
    let detail: String
    let completed: Bool
}

@MainActor
final class CalendarReminderSync: ObservableObject {
    private let store = EKEventStore()
    @Published private(set) var sources: [CalendarSource] = []
    @Published private(set) var selected: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "calendarSyncSources") ?? [])
    @Published private(set) var status = ""
    @Published private(set) var busy = false
    @Published private(set) var eventAccess = false
    @Published private(set) var reminderAccess = false
    private var lastSync: Date?

    func request(_ type: EKEntityType) async {
        do {
            let allowed = type == .event
                ? try await store.requestFullAccessToEvents()
                : try await store.requestFullAccessToReminders()
            status = allowed ? "Access enabled. Sources select karein." : "System Settings mein access allow karein."
            refreshSources()
        } catch { status = error.localizedDescription }
    }

    func refreshSources() {
        eventAccess = EKEventStore.authorizationStatus(for: .event) == .fullAccess
        reminderAccess = EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
        var result: [CalendarSource] = []
        for type in [EKEntityType.event, .reminder] {
            guard EKEventStore.authorizationStatus(for: type) == .fullAccess else { continue }
            result += store.calendars(for: type).map {
                CalendarSource(id: $0.calendarIdentifier, title: $0.source.title + " · " + $0.title +
                               (type == .event ? " (Calendar)" : " (Reminders)"), type: type)
            }
        }
        sources = result.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    func toggle(_ id: String) {
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
        UserDefaults.standard.set(Array(selected), forKey: "calendarSyncSources")
        lastSync = nil
    }

    func fetch(force: Bool = false) async -> (items: [CalendarImport], sourceIDs: Set<String>)? {
        guard !busy, force || lastSync == nil || Date().timeIntervalSince(lastSync!) >= 300 else { return nil }
        refreshSources()
        let available = sources.filter { selected.contains($0.id) }
        guard !available.isEmpty else { return nil }
        busy = true
        defer { busy = false }
        let ids = Set(available.map(\.id))
        let calendars = available.compactMap { store.calendar(withIdentifier: $0.id) }
        let eventCalendars = calendars.filter { $0.allowedEntityTypes.contains(.event) }
        let reminderCalendars = calendars.filter { $0.allowedEntityTypes.contains(.reminder) }
        let now = Date(), cal = Calendar.current
        let start = cal.date(byAdding: .day, value: -7, to: now) ?? now
        let end = cal.date(byAdding: .year, value: 1, to: now) ?? now
        var items: [CalendarImport] = []
        if !eventCalendars.isEmpty {
            let predicate = store.predicateForEvents(withStart: start, end: end, calendars: eventCalendars)
            for event in store.events(matching: predicate) {
                guard let date = event.startDate, let id = event.eventIdentifier else { continue }
                let key = "event:" + event.calendar.calendarIdentifier + ":" + id + ":" + String(date.timeIntervalSince1970)
                items.append(CalendarImport(key: key, source: event.calendar.title, sourceID: event.calendar.calendarIdentifier, date: date,
                                            title: event.title ?? "Calendar event", detail: event.notes ?? "",
                                            completed: (event.endDate ?? date) < now))
            }
        }
        if !reminderCalendars.isEmpty {
            let predicate = store.predicateForReminders(in: reminderCalendars)
            let reminders: [EKReminder]? = await withCheckedContinuation { continuation in
                store.fetchReminders(matching: predicate) { continuation.resume(returning: $0) }
            }
            guard let reminders else { status = "Reminders fetch fail hua."; return nil }
            for reminder in reminders {
                guard let date = reminder.dueDateComponents.flatMap({ cal.date(from: $0) }) else { continue }
                items.append(CalendarImport(key: "reminder:" + reminder.calendar.calendarIdentifier + ":" + reminder.calendarItemIdentifier,
                                            source: reminder.calendar.title, sourceID: reminder.calendar.calendarIdentifier, date: date, title: reminder.title ?? "Reminder",
                                            detail: reminder.notes ?? "", completed: reminder.isCompleted))
            }
        }
        lastSync = now
        status = "\(items.count) items synced · " + now.formatted(date: .omitted, time: .shortened)
        return (items, ids)
    }
}
