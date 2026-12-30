import Foundation
import UserNotifications

enum ReminderRepeat: String, Codable, CaseIterable, Identifiable {
    case once = "Once", daily = "Daily", weekly = "Weekly", monthly = "Monthly", yearly = "Yearly"
    var id: Self { self }
    func next(after date: Date) -> Date? {
        let component: Calendar.Component
        switch self {
        case .once: return nil
        case .daily: component = .day
        case .weekly: component = .weekOfYear
        case .monthly: component = .month
        case .yearly: component = .year
        }
        return Calendar.current.date(byAdding: component, value: 1, to: date)
    }
}

enum ReminderCategory: String, Codable, CaseIterable, Identifiable {
    case wellness = "Health & wellness", productivity = "Productivity", maintenance = "Mac maintenance"
    case focus = "Focus & habits", learning = "Learning", custom = "Custom", idea = "AI idea"
    var id: Self { self }
    var icon: String {
        switch self {
        case .wellness: "heart"
        case .productivity: "checklist"
        case .maintenance: "internaldrive"
        case .focus: "scope"
        case .learning: "book"
        case .custom: "bell"
        case .idea: "sparkles"
        }
    }
}

struct LocalReminder: Codable, Identifiable {
    var id = UUID()
    var date: Date
    var text: String
    var detail = ""
    var category = ReminderCategory.custom
    var repeatRule = ReminderRepeat.once
    var enabled = true
    var completed = false
    var delivered = false
    var weekdays: Set<Int> = []
    var months: Set<Int> = []
    var externalKey: String? = nil
    var sourceName: String? = nil
    var sourceID: String? = nil

    func next(after date: Date) -> Date? {
        let calendar = Calendar.current
        switch repeatRule {
        case .once: return nil
        case .daily, .weekly:
            guard repeatRule == .daily, !weekdays.isEmpty else { return repeatRule.next(after: date) }
            for offset in 1...7 {
                if let next = calendar.date(byAdding: .day, value: offset, to: date),
                   weekdays.contains(calendar.component(.weekday, from: next)) { return next }
            }
            return nil
        case .monthly, .yearly:
            let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
            guard let year = parts.year, let month = parts.month, let day = parts.day else { return nil }
            let allowed = months.isEmpty ? (repeatRule == .monthly ? Set(1...12) : Set([month])) : months
            for offset in 0..<61 {
                guard let base = calendar.date(from: DateComponents(year: year, month: month + offset, day: 1)) else { continue }
                let ym = calendar.dateComponents([.year, .month], from: base)
                guard let m = ym.month, let y = ym.year, allowed.contains(m) else { continue }
                var candidate = DateComponents(year: y, month: m, day: day, hour: parts.hour, minute: parts.minute, second: parts.second)
                candidate.calendar = calendar
                if let next = calendar.date(from: candidate), next > date,
                   calendar.component(.day, from: next) == day, calendar.component(.month, from: next) == m { return next }
            }
            return nil
        }
    }

    init(date: Date, text: String, detail: String = "", category: ReminderCategory = .custom,
         repeatRule: ReminderRepeat = .once) {
        self.date = date; self.text = text; self.detail = detail
        self.category = category; self.repeatRule = repeatRule
    }
    enum CodingKeys: String, CodingKey { case id, date, text, detail, category, repeatRule, enabled, completed, delivered, weekdays, months, externalKey, sourceName, sourceID }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        date = try c.decode(Date.self, forKey: .date)
        text = try c.decode(String.self, forKey: .text)
        detail = try c.decodeIfPresent(String.self, forKey: .detail) ?? ""
        category = try c.decodeIfPresent(ReminderCategory.self, forKey: .category) ?? .custom
        repeatRule = try c.decodeIfPresent(ReminderRepeat.self, forKey: .repeatRule) ?? .once
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        completed = try c.decodeIfPresent(Bool.self, forKey: .completed) ?? false
        delivered = try c.decodeIfPresent(Bool.self, forKey: .delivered) ?? false
        weekdays = try c.decodeIfPresent(Set<Int>.self, forKey: .weekdays) ?? []
        months = try c.decodeIfPresent(Set<Int>.self, forKey: .months) ?? []
        externalKey = try c.decodeIfPresent(String.self, forKey: .externalKey)
        sourceName = try c.decodeIfPresent(String.self, forKey: .sourceName)
        sourceID = try c.decodeIfPresent(String.self, forKey: .sourceID)
    }
}

@MainActor
final class ReminderService: ObservableObject {
    let calendarSync = CalendarReminderSync()
    var onNudge: ((String) -> Void)?
    var generateIdea: ((Set<ReminderCategory>) async throws -> (String, String))?
    @Published private(set) var scheduled: [LocalReminder] = []
    @Published var nudges = false { didSet { save(nudges, "nudges"); nextNudge = nil } }
    @Published var nudgeMinutes = 60 { didSet { save(nudgeMinutes, "nudgeMinutes"); nextNudge = nil } }
    @Published var ideaCategories: Set<ReminderCategory> = [.wellness, .productivity, .maintenance] {
        didSet { save(ideaCategories.map(\.rawValue), "ideaCategories") }
    }
    @Published var hourly = false { didSet { save(hourly, "reminderHourly") } }
    @Published var muted = false { didSet {
        save(muted, "reminderMuted")
        if muted { voiceOutput.stop() }
    } }
    @Published var intervalMinutes = 45 { didSet { save(intervalMinutes, "reminderInterval"); nextInterval = nil } }
    @Published var intervalEnabled = false { didSet { save(intervalEnabled, "reminderIntervalEnabled"); nextInterval = nil } }
    @Published var reminderText = "Thoda paani piyein aur stretch karein." { didSet { save(reminderText, "reminderText") } }
    @Published private(set) var notificationsEnabled = false
    @Published var quietEnabled = true { didSet { save(quietEnabled, "quietEnabled"); syncNotifications() } }
    @Published var quietStart = 22 { didSet { save(quietStart, "quietStart"); syncNotifications() } }
    @Published var quietEnd = 8 { didSet { save(quietEnd, "quietEnd"); syncNotifications() } }
    @Published var lastMessage = ""
    private let voiceOutput = LocalVoiceOutput()
    var onPlaybackChanged: ((Bool) -> Void)?
    var onVoiceError: ((String) -> Void)?
    private var timer: Timer?
    private var lastHour: Int?
    private var nextInterval: Date?
    private var nextNudge: Date?
    private var generating = false
    private var notificationRevision = UUID()

    private func save(_ value: Any, _ key: String) { UserDefaults.standard.set(value, forKey: key) }
    private func saveScheduled() {
        if let data = try? JSONEncoder().encode(scheduled) { save(data, "scheduledReminders") }
        syncNotifications()
    }
    func add(_ text: String, at date: Date) {
        add(LocalReminder(date: date, text: text))
    }
    func add(_ item: LocalReminder) { scheduled.append(item); saveScheduled() }
    func update(_ item: LocalReminder) {
        guard let index = scheduled.firstIndex(where: { $0.id == item.id }) else { return }
        scheduled[index] = item; saveScheduled()
    }
    func remove(_ id: UUID) { scheduled.removeAll { $0.id == id }; saveScheduled() }
    func setEnabled(_ id: UUID, _ value: Bool) {
        guard let index = scheduled.firstIndex(where: { $0.id == id }) else { return }
        scheduled[index].enabled = value; saveScheduled()
    }
    func complete(_ id: UUID, _ value: Bool) {
        guard let index = scheduled.firstIndex(where: { $0.id == id }) else { return }
        scheduled[index].completed = value
        if !value { scheduled[index].delivered = false }
        saveScheduled()
    }

    init() {
        voiceOutput.onPlaybackChanged = { [weak self] in self?.onPlaybackChanged?($0) }
        voiceOutput.onError = { [weak self] in self?.onVoiceError?($0) }
        let d = UserDefaults.standard
        if let data = d.data(forKey: "scheduledReminders"), let items = try? JSONDecoder().decode([LocalReminder].self, from: data) { scheduled = items }
        notificationsEnabled = d.bool(forKey: "reminderNotifications")
        nudges = d.bool(forKey: "nudges")
        nudgeMinutes = d.object(forKey: "nudgeMinutes") as? Int ?? 60
        if let values = d.stringArray(forKey: "ideaCategories") { ideaCategories = Set(values.compactMap(ReminderCategory.init(rawValue:))) }
        hourly = d.bool(forKey: "reminderHourly")
        muted = d.bool(forKey: "reminderMuted")
        intervalMinutes = d.object(forKey: "reminderInterval") as? Int ?? 45
        intervalEnabled = d.bool(forKey: "reminderIntervalEnabled")
        reminderText = d.string(forKey: "reminderText") ?? reminderText
        quietEnabled = d.object(forKey: "quietEnabled") as? Bool ?? true
        quietStart = d.object(forKey: "quietStart") as? Int ?? 22
        quietEnd = d.object(forKey: "quietEnd") as? Int ?? 8
    }

    func start() {
        guard timer == nil else { return }
        lastHour = Calendar.current.component(.hour, from: Date())
        syncNotifications()
        Task { @MainActor in await syncCalendars() }
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }
    func setNotifications(_ enabled: Bool) {
        if !enabled {
            notificationsEnabled = false
            save(false, "reminderNotifications")
            syncNotifications()
            return
        }
        Task { @MainActor in
            do {
                let allowed = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
                notificationsEnabled = allowed
                save(allowed, "reminderNotifications")
                if !allowed { lastMessage = "System Settings mein MacPulse notifications allow karein." }
                syncNotifications()
            } catch { lastMessage = error.localizedDescription }
        }
    }

    private func syncNotifications() {
        let center = UNUserNotificationCenter.current()
        let prefix = "macpulse.reminder."
        notificationRevision = UUID()
        let revision = notificationRevision
        Task { @MainActor [weak self] in
            let requests = await center.pendingNotificationRequests()
            guard let self, self.notificationRevision == revision else { return }
            let ids = requests.map(\.identifier).filter { $0.hasPrefix(prefix) }
            center.removePendingNotificationRequests(withIdentifiers: ids)
            guard self.notificationsEnabled else { return }
            let now = Date()
            let calendar = Calendar.current
            @MainActor func outsideQuiet(_ date: Date) -> Date {
                guard self.quietEnabled, self.quietStart != self.quietEnd else { return date }
                let hour = calendar.component(.hour, from: date)
                let quiet = self.quietStart < self.quietEnd
                    ? hour >= self.quietStart && hour < self.quietEnd
                    : hour >= self.quietStart || hour < self.quietEnd
                guard quiet else { return date }
                return calendar.nextDate(after: date, matching: DateComponents(hour: self.quietEnd, minute: 0, second: 0),
                                         matchingPolicy: .nextTime) ?? date
            }
            var entries: [(Date, LocalReminder, Int)] = []
            for item in self.scheduled where item.enabled && !item.completed && !item.delivered {
                var date = item.date
                for index in 0..<60 {
                    if date > now { entries.append((outsideQuiet(date), item, index)) }
                    guard let next = item.next(after: date), next > date else { break }
                    date = next
                    if date.timeIntervalSince(now) > 60 * 86400 { break }
                }
            }
            for (date, item, index) in entries.sorted(by: { $0.0 < $1.0 }).prefix(60) {
                let content = UNMutableNotificationContent()
                content.title = item.text
                content.body = item.detail.isEmpty ? "MacPulse reminder" : item.detail
                if !self.muted { content.sound = .default }
                let components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
                let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
                let request = UNNotificationRequest(identifier: prefix + item.id.uuidString + "." + String(index),
                                                    content: content, trigger: trigger)
                center.add(request, withCompletionHandler: nil)
            }
        }
    }

    func preview(_ text: String) { voiceOutput.speak(text) }

    func toggleCalendarSource(_ id: String) {
        let wasSelected = calendarSync.selected.contains(id)
        calendarSync.toggle(id)
        if wasSelected {
            scheduled.removeAll { $0.sourceID == id && $0.externalKey != nil }
            saveScheduled()
        } else {
            Task { @MainActor in await syncCalendars(force: true) }
        }
    }

    func syncCalendars(force: Bool = false) async {
        guard let result = await calendarSync.fetch(force: force) else { return }
        let keys = Set(result.items.map(\.key))
        scheduled.removeAll { item in
            guard let key = item.externalKey else { return false }
            return item.sourceID.map { result.sourceIDs.contains($0) } == true && !keys.contains(key)
        }
        for entry in result.items where calendarSync.selected.contains(entry.sourceID) {
            if let index = scheduled.firstIndex(where: { $0.externalKey == entry.key }) {
                scheduled[index].date = entry.date; scheduled[index].text = entry.title
                scheduled[index].detail = entry.detail; scheduled[index].completed = entry.completed
                scheduled[index].sourceName = entry.source
                scheduled[index].sourceID = entry.sourceID
            } else {
                var item = LocalReminder(date: entry.date, text: entry.title, detail: entry.detail)
                item.externalKey = entry.key; item.sourceName = entry.source; item.sourceID = entry.sourceID
                item.completed = entry.completed
                // External calendars own delivery; do not duplicate their alerts.
                item.enabled = false
                scheduled.append(item)
            }
        }
        saveScheduled()
    }

    private func tick() {
        Task { @MainActor in await syncCalendars() }
        let now = Date()
        let hour = Calendar.current.component(.hour, from: now)
        let changed = hour != lastHour
        lastHour = hour
        let quiet = quietEnabled && quietStart != quietEnd &&
            (quietStart < quietEnd ? (hour >= quietStart && hour < quietEnd) : (hour >= quietStart || hour < quietEnd))
        if !quiet {
            let due = scheduled.filter { $0.enabled && !$0.completed && !$0.delivered && $0.date <= now }
            if !due.isEmpty {
                let message = due.map(\.text).joined(separator: "। ")
                announce(message)
                onNudge?(message)
                for item in due {
                    guard let index = scheduled.firstIndex(where: { $0.id == item.id }) else { continue }
                    if item.repeatRule != .once {
                        var next = item.date
                        while next <= now, let advanced = item.next(after: next), advanced > next { next = advanced }
                        scheduled[index].date = next
                    } else { scheduled[index].delivered = true }
                }
                saveScheduled()
            }
        }
        if nudges {
            if nextNudge == nil { nextNudge = now.addingTimeInterval(Double(max(5, nudgeMinutes)) * 60) }
            if let due = nextNudge, now >= due {
                nextNudge = now.addingTimeInterval(Double(max(5, nudgeMinutes)) * 60)
                if !quiet && !generating, let generateIdea, !ideaCategories.isEmpty {
                    generating = true
                    Task { @MainActor in
                        defer { generating = false }
                        do {
                            let (title, detail) = try await generateIdea(ideaCategories)
                            guard nudges else { return }
                            let item = LocalReminder(date: Date(), text: title, detail: detail, category: .idea)
                            var saved = item; saved.completed = true; saved.delivered = true
                            add(saved)
                            announce(title + "। " + detail)
                            onNudge?(title + " · " + detail)
                        } catch { lastMessage = "Local AI idea generate nahi hui: " + error.localizedDescription }
                    }
                }
            }
        }
        if hourly && changed && !quiet { announce(AnnouncementTime.spoken(now) + " एक छोटा break ले लें।") }
        if intervalEnabled {
            if nextInterval == nil { nextInterval = now.addingTimeInterval(Double(max(1, intervalMinutes)) * 60) }
            if let due = nextInterval, now >= due {
                if !quiet { announce(reminderText) }
                nextInterval = now.addingTimeInterval(Double(max(1, intervalMinutes)) * 60)
            }
        }
    }
    private func announce(_ text: String) {
        lastMessage = text
        if !muted { voiceOutput.speak(text) }
    }
}
