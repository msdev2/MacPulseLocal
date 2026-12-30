import SwiftUI
import AppKit

private enum ReminderFilter: String, CaseIterable {
    case all = "All", today = "Today", month = "This month", upcoming = "Upcoming", completed = "Completed"
    var icon: String {
        switch self {
        case .all: "square.grid.2x2"
        case .today: "calendar"
        case .month: "calendar.circle"
        case .upcoming: "play"
        case .completed: "checkmark.circle"
        }
    }
}

private enum CalendarScale: String, CaseIterable {
    case daily = "Daily", weekly = "Weekly", monthly = "Monthly", yearly = "Yearly"
    var component: Calendar.Component {
        switch self {
        case .daily: .day
        case .weekly: .weekOfYear
        case .monthly: .month
        case .yearly: .year
        }
    }
}

struct ReminderSettingsView: View {
    @ObservedObject var service: ReminderService
    @State private var filter = ReminderFilter.month
    @AppStorage("remindersCalendarView") private var calendarVisible = true
    @AppStorage("remindersCalendarScale") private var scaleRaw = CalendarScale.monthly.rawValue
    private var scale: CalendarScale { CalendarScale(rawValue: scaleRaw) ?? .monthly }
    @State private var month = Date()
    @State private var selectedDay: Date?
    @State private var search = ""
    @State private var categoryFilter = "All categories"
    @State private var editing: LocalReminder?
    @State private var removal: LocalReminder?

    private var matching: [LocalReminder] {
        service.scheduled.filter { item in
            let today = Calendar.current.isDateInToday(item.date)
            let matchesFilter: Bool
            switch filter {
            case .all: matchesFilter = true
            case .today: matchesFilter = today && !item.completed
            case .month: matchesFilter = Calendar.current.isDate(item.date, equalTo: month, toGranularity: calendarVisible ? scale.component : .month)
            case .upcoming: matchesFilter = item.date > Date() && !today && !item.completed
            case .completed: matchesFilter = item.completed
            }
            return matchesFilter && (categoryFilter == "All categories" || categoryFilter == item.category.rawValue)
                && (search.isEmpty || (item.text + " " + item.detail).localizedCaseInsensitiveContains(search))
        }.sorted { $0.date < $1.date }
    }

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if geo.size.width >= 920 {
                        HStack(alignment: .top, spacing: 16) {
                            taskArea.frame(maxWidth: .infinity)
                            automation.frame(width: 305)
                        }
                    } else {
                        taskArea
                        automation
                    }
                }.padding(22).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background { WorkspaceBackdrop() }
        .sheet(item: $editing) { item in
            ReminderEditor(item: item, isNew: !service.scheduled.contains(where: { $0.id == item.id }),
                           cancel: { editing = nil }, save: { updated in
                if service.scheduled.contains(where: { $0.id == updated.id }) { service.update(updated) }
                else { service.add(updated) }
                editing = nil
            })
        }
        .sheet(item: $removal) { item in
            ActionConfirmationSheet(title: "Remove reminder?", detail: item.text,
                                    actionTitle: "Remove reminder", cancel: { removal = nil },
                                    action: { service.remove(item.id); removal = nil })
        }
    }

    private var taskArea: some View {
        VStack(alignment: .leading, spacing: 14) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 125), spacing: 9)], spacing: 9) {
                stat("Total", count: service.scheduled.count, icon: "calendar", tint: .indigo)
                stat("Today", count: service.scheduled.filter { Calendar.current.isDateInToday($0.date) && !$0.completed }.count, icon: "clock", tint: .orange)
                stat("Upcoming", count: service.scheduled.filter { $0.date > Date() && !Calendar.current.isDateInToday($0.date) && !$0.completed }.count, icon: "play", tint: .blue)
                stat("Completed", count: service.scheduled.filter(\.completed).count, icon: "checkmark.circle", tint: .green)
            }
            VStack(alignment: .leading, spacing: 14) {
                ViewThatFits(in: .horizontal) {
                    HStack { filterButtons }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 100))]) { filterButtons }
                }
                HStack {
                    TextField("Search reminders…", text: $search).textFieldStyle(.plain).workspaceInput()
                    WorkspaceMenu(title: "Category", selection: $categoryFilter,
                                  options: ["All categories"] + ReminderCategory.allCases.map(\.rawValue))
                        .frame(maxWidth: 180)
                }
                HStack {
                    Spacer()
                    Picker("View", selection: $calendarVisible) {
                        Image(systemName: "list.bullet").accessibilityLabel("List view").tag(false)
                        Image(systemName: "calendar").accessibilityLabel("Calendar view").tag(true)
                    }.pickerStyle(.segmented).frame(width: 90)
                    .disabled(filter == .all)
                }
                if calendarVisible && filter != .all {
                    WorkspaceMenu(title: "Calendar period", selection: $scaleRaw, options: CalendarScale.allCases.map(\.rawValue))
                        .frame(maxWidth: 190)
                        .onChange(of: scaleRaw) { _, _ in filter = .month; selectedDay = nil }
                    if scale == .monthly { monthGrid } else { periodGrid }
                }
                group("Today", icon: "calendar", tint: .pink, items: visibleItems.filter { !$0.completed && Calendar.current.isDateInToday($0.date) })
                group("Upcoming", icon: "play", tint: .indigo, items: visibleItems.filter { !$0.completed && $0.date > Date() && !Calendar.current.isDateInToday($0.date) })
                group("Earlier", icon: "clock", tint: .orange, items: visibleItems.filter { !$0.completed && $0.date <= Date() && !Calendar.current.isDateInToday($0.date) })
                group("Completed", icon: "checkmark.circle", tint: .green, items: visibleItems.filter(\.completed))
                if visibleItems.isEmpty { Text("Matching reminders nahi mile. Add Reminder se naya banayein.").foregroundStyle(.secondary) }
            }.padding(16).modifier(GlassCard())
            Button { editing = LocalReminder(date: Date().addingTimeInterval(3600), text: "") } label: {
                Label("Add reminder", systemImage: "plus")
            }.buttonStyle(PremiumButtonStyle(prominent: true))
        }
    }

    private var visibleItems: [LocalReminder] {
        guard calendarVisible, let selectedDay else { return matching }
        return matching.filter {
            Calendar.current.isDate($0.date, equalTo: selectedDay, toGranularity: scale == .yearly ? .month : .day)
        }
    }

    private var monthGrid: some View {
        let cal = Calendar.current
        let first = cal.date(from: cal.dateComponents([.year, .month], from: month)) ?? month
        let offset = (cal.component(.weekday, from: first) - cal.firstWeekday + 7) % 7
        let count = cal.range(of: .day, in: .month, for: first)?.count ?? 30
        let weekdays = cal.shortStandaloneWeekdaySymbols
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(month.formatted(.dateTime.month(.wide).year())).font(.system(.title3, design: .rounded).bold())
                Spacer()
                Button { changeMonth(-1) } label: { Image(systemName: "chevron.left") }
                Button("Today") { month = Date(); selectedDay = nil; filter = .month }
                Button { changeMonth(1) } label: { Image(systemName: "chevron.right") }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
                ForEach(0..<7, id: \.self) { index in
                    Text(weekdays[(cal.firstWeekday - 1 + index) % 7])
                        .font(.caption2.bold()).foregroundStyle(.secondary)
                }
                ForEach(0..<(offset + count), id: \.self) { index in
                    if index < offset {
                        Color.clear.frame(height: 42)
                    } else if let day = cal.date(byAdding: .day, value: index - offset, to: first) {
                        let entries = matching.filter { cal.isDate($0.date, inSameDayAs: day) }.count
                        Button {
                            selectedDay = selectedDay.map { cal.isDate($0, inSameDayAs: day) } == true ? nil : day
                        } label: {
                            VStack(spacing: 3) {
                                Text("\(index - offset + 1)").font(.subheadline.weight(.semibold))
                                Text(entries > 0 ? "\(entries) items" : " ")
                                    .font(.system(size: 9)).foregroundStyle(.secondary)
                            }.frame(maxWidth: .infinity, minHeight: 42)
                                .background(selectedDay.map { cal.isDate($0, inSameDayAs: day) } == true
                                            ? Color.indigo.opacity(0.24) : Color.indigo.opacity(0.06),
                                            in: RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8)
                                    .strokeBorder(cal.isDateInToday(day) ? Color.indigo : .clear))
                        }.buttonStyle(.plain).pointerCursor()
                    }
                }
            }
        }.padding(12).modifier(GlassCard(tint: .blue))
    }

    private func changeMonth(_ amount: Int) {
        if let next = Calendar.current.date(byAdding: .month, value: amount, to: month) {
            month = next; selectedDay = nil; filter = .month
        }
    }

    private var periodGrid: some View {
        let cal = Calendar.current
        let interval = cal.dateInterval(of: scale.component, for: month)
        let first = interval?.start ?? month
        let count = scale == .yearly ? 12 : scale == .weekly ? 7 : 1
        let unit: Calendar.Component = scale == .yearly ? .month : .day
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button { movePeriod(-1) } label: { Image(systemName: "chevron.left") }
                Text(scale == .yearly ? month.formatted(.dateTime.year()) : first.formatted(date: .abbreviated, time: .omitted))
                    .font(.headline)
                Spacer()
                Button("Today") { month = Date(); selectedDay = nil }
                Button { movePeriod(1) } label: { Image(systemName: "chevron.right") }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 70))], spacing: 6) {
                ForEach(0..<count, id: \.self) { offset in
                    if let date = cal.date(byAdding: unit, value: offset, to: first) {
                        Button {
                            selectedDay = selectedDay == date ? nil : date
                        } label: {
                            VStack {
                                Text(scale == .yearly ? date.formatted(.dateTime.month(.abbreviated)) : date.formatted(.dateTime.weekday(.abbreviated).day()))
                                Text("\(matching.filter { cal.isDate($0.date, equalTo: date, toGranularity: unit) }.count) items")
                                    .font(.caption2)
                            }.frame(maxWidth: .infinity, minHeight: 44)
                                .background(selectedDay == date ? Color.indigo.opacity(0.25) : Color.indigo.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                        }.buttonStyle(.plain).pointerCursor()
                    }
                }
            }
        }.padding(12).modifier(GlassCard(tint: .blue))
    }

    private func movePeriod(_ amount: Int) {
        if let next = Calendar.current.date(byAdding: scale.component, value: amount, to: month) {
            month = next; selectedDay = nil; filter = .month
        }
    }

    @ViewBuilder private var filterButtons: some View {
        ForEach(ReminderFilter.allCases, id: \.self) { option in
            Button {
                filter = option
                selectedDay = nil
                if option == .month { month = Date() }
            } label: {
                Label(option.rawValue, systemImage: option.icon)
                    .font(.subheadline.weight(.semibold)).padding(8)
                    .foregroundStyle(filter == option ? Color.white : Color.primary)
                    .background(filter == option ? Color.indigo : Color.indigo.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
            }.buttonStyle(.plain).pointerCursor()
        }
    }

    private func stat(_ title: String, count: Int, icon: String, tint: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(tint).font(.title3)
                .padding(9).background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text("\(count)").font(.system(.title2, design: .rounded).bold())
                Text(title).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }.padding(10).modifier(GlassCard(tint: tint))
    }

    @ViewBuilder private func group(_ title: String, icon: String, tint: Color, items: [LocalReminder]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Label("\(title) (\(items.count))", systemImage: icon).font(.headline)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                    .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
                ForEach(items) { item in
                    HStack(spacing: 9) {
                        if item.externalKey == nil {
                            Toggle("Enabled", isOn: Binding(get: { item.enabled }, set: { service.setEnabled(item.id, $0) }))
                            .labelsHidden().toggleStyle(.switch).disabled(item.completed)
                        Button { service.complete(item.id, !item.completed) } label: {
                            Image(systemName: item.completed ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(item.completed ? Color.green : Color.indigo)
                        }.buttonStyle(.plain).pointerCursor().help(item.completed ? "Mark incomplete" : "Mark complete")
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.text).font(.subheadline.weight(.semibold))
                                .strikethrough(item.completed)
                            if !item.detail.isEmpty { Text(item.detail).font(.caption).foregroundStyle(.secondary) }
                            Text(dateLabel(item) + (item.sourceName.map { " · " + $0 } ?? ""))
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        if item.externalKey == nil {
                            Button { editing = item } label: { Image(systemName: "pencil") }.help("Edit reminder")
                            Button(role: .destructive) { removal = item } label: { Image(systemName: "trash") }.help("Remove reminder")
                        } else { Image(systemName: "calendar").foregroundStyle(.secondary).help("Edit in source calendar") }
                    }.buttonStyle(.plain).pointerCursor().padding(.vertical, 6)
                    Divider()
                }
            }
        }
    }

    private func dateLabel(_ item: LocalReminder) -> String {
        let day = Calendar.current.isDateInToday(item.date) ? "Today" :
            Calendar.current.isDateInTomorrow(item.date) ? "Tomorrow" : item.date.formatted(date: .abbreviated, time: .omitted)
        return day + " · " + AnnouncementTime.display(item.date) + (item.repeatRule == .once ? "" : " · " + item.repeatRule.rawValue)
            + (item.delivered && !item.completed ? " · Announced" : "")
    }

    private var automation: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Settings & automation", systemImage: "gearshape")
                .font(.system(.title3, design: .rounded).bold())
            automationCard("Hourly announcement", icon: "speaker.wave.2", enabled: $service.hourly) {
                Text("Har ghante current time 12 hour format mein announce hoga.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            automationCard("Interval reminder", icon: "clock", enabled: $service.intervalEnabled) {
                WorkspaceMenu(title: "Interval", selection: $service.intervalMinutes,
                              options: [1, 5, 10, 15, 30, 45, 60, 90, 120, 180, 360, 720, 1440], display: { "\($0) minutes" })
                TextField("Reminder message", text: $service.reminderText, axis: .vertical).textFieldStyle(.plain).workspaceInput()
                Button { service.preview(service.reminderText) } label: { Label("Preview voice", systemImage: "play") }
            }
            automationCard("Idea announcements", icon: "sparkles", enabled: $service.nudges) {
                Text("Local AI selected categories ke hisaab se ideas banayega.").font(.caption).foregroundStyle(.secondary)
                WorkspaceMenu(title: "Generate every", selection: $service.nudgeMinutes,
                              options: [5, 15, 30, 45, 60, 90, 120, 180, 360, 720, 1440], display: { "\($0) minutes" })
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 112))], spacing: 6) {
                    ForEach(ReminderCategory.allCases.filter { $0 != .idea }) { category in
                        Toggle(isOn: Binding(get: { service.ideaCategories.contains(category) }, set: { enabled in
                            if enabled { service.ideaCategories.insert(category) } else { service.ideaCategories.remove(category) }
                        })) {
                            Label(category.rawValue, systemImage: category.icon).font(.caption)
                        }.toggleStyle(.switch).controlSize(.mini).padding(6)
                            .background(.indigo.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
            automationCard("Quiet hours", icon: "moon", enabled: $service.quietEnabled) {
                WorkspaceMenu(title: "From", selection: $service.quietStart, options: Array(0..<24), display: hourLabel)
                WorkspaceMenu(title: "To", selection: $service.quietEnd, options: Array(0..<24), display: hourLabel)
                Text("Quiet hours mein announcements next available time tak wait karte hain.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            CalendarSyncSettings(service: service, sync: service.calendarSync)
            Toggle("macOS notifications", isOn: Binding(get: { service.notificationsEnabled }, set: { service.setNotifications($0) }))
            Text("Notifications ke liye macOS permission chahiye. Repeat reminders agle 60 occurrences tak schedule hote hain.")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("Mute voice announcements", isOn: $service.muted)
            if !service.lastMessage.isEmpty { Text(service.lastMessage).font(.caption).foregroundStyle(.secondary) }
            Text("Scheduling MacPulse running hone par active rehti hai.").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func hourLabel(_ hour: Int) -> String {
        "\(hour % 12 == 0 ? 12 : hour % 12):00 \(hour < 12 ? "AM" : "PM")"
    }

    private func automationCard<Content: View>(_ title: String, icon: String, enabled: Binding<Bool>,
                                               @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: enabled) { Label(title, systemImage: icon).font(.subheadline.bold()) }.toggleStyle(.switch)
            content().disabled(!enabled.wrappedValue).opacity(enabled.wrappedValue ? 1 : 0.55)
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).modifier(GlassCard(tint: .purple))
    }
}

private struct ReminderEditor: View {
    @State var item: LocalReminder
    let isNew: Bool
    let cancel: () -> Void
    let save: (LocalReminder) -> Void
    private let days = Calendar.current.shortWeekdaySymbols
    private let months = Calendar.current.shortMonthSymbols

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            WorkspaceSectionHeader(title: isNew ? "Add reminder" : "Edit reminder",
                                   subtitle: "Task aur schedule set karein.", icon: "bell.badge")
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Task details").font(.headline)
                    TextField("Reminder title", text: $item.text).textFieldStyle(.plain).workspaceInput()
                    TextField("Details (optional)", text: $item.detail, axis: .vertical)
                        .textFieldStyle(.plain).workspaceInput().lineLimit(2...4)
                    WorkspaceMenu(title: "Category", selection: $item.category,
                                  options: ReminderCategory.allCases.filter { $0 != .idea }, display: { $0.rawValue })
                    Divider()
                    Text("Schedule").font(.headline)
                    Text("Start date & time").font(.subheadline.bold())
                    DatePicker("Start date & time", selection: $item.date)
                        .labelsHidden().datePickerStyle(.field).environment(\.locale, Locale(identifier: "en_US"))
                        .workspaceInput()
                    WorkspaceMenu(title: "Repeat", selection: $item.repeatRule, options: ReminderRepeat.allCases, display: { $0.rawValue })
                    if item.repeatRule == .daily {
                        Text("Days of week").font(.subheadline.bold())
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 8) {
                            ForEach(1...7, id: \.self) { day in
                                choice(days[day - 1], selected: Binding(get: { item.weekdays.contains(day) }, set: {
                                    if $0 { item.weekdays.insert(day) } else { item.weekdays.remove(day) }
                                }))
                            }
                        }
                        Text("Selected days par reminder repeat hoga.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if item.repeatRule == .monthly || item.repeatRule == .yearly {
                        Text("Months").font(.subheadline.bold())
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 5) {
                            ForEach(1...12, id: \.self) { month in
                                choice(months[month - 1], selected: Binding(get: { item.months.contains(month) }, set: {
                                    if $0 { item.months.insert(month) } else { item.months.remove(month) }
                                }))
                            }
                        }
                        Text("Selected months mein start date ke day par repeat hoga.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Toggle("Enabled", isOn: $item.enabled)
                }.padding(.vertical, 4)
            }
            .onChange(of: item.repeatRule) { _, rule in
                item.weekdays = rule == .daily ? Set(1...7) : []
                item.months = rule == .monthly ? Set(1...12) :
                    rule == .yearly ? [Calendar.current.component(.month, from: item.date)] : []
            }
            .onAppear {
                if item.repeatRule == .daily && item.weekdays.isEmpty { item.weekdays = Set(1...7) }
                if item.repeatRule == .monthly && item.months.isEmpty { item.months = Set(1...12) }
                if item.repeatRule == .yearly && item.months.isEmpty {
                    item.months = [Calendar.current.component(.month, from: item.date)]
                }
            }
            HStack {
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button("Save reminder") {
                    item.text = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    item.delivered = false
                    if item.repeatRule != .daily { item.weekdays = [] }
                    if item.repeatRule != .monthly && item.repeatRule != .yearly { item.months = [] }
                    let cal = Calendar.current
                    let dayOK = item.weekdays.isEmpty || item.weekdays.contains(cal.component(.weekday, from: item.date))
                    let monthOK = item.months.isEmpty || item.months.contains(cal.component(.month, from: item.date))
                    if (item.repeatRule == .daily && !dayOK) ||
                        ((item.repeatRule == .monthly || item.repeatRule == .yearly) && !monthOK) {
                        if let next = item.next(after: item.date) { item.date = next }
                    }
                    save(item)
                }.buttonStyle(PremiumButtonStyle(prominent: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                              (item.repeatRule == .daily && item.weekdays.isEmpty) ||
                              ((item.repeatRule == .monthly || item.repeatRule == .yearly) && item.months.isEmpty))
            }
        }.padding(22).frame(width: 510, height: 520)
    }

    private func choice(_ title: String, selected: Binding<Bool>) -> some View {
        HStack(spacing: 5) {
            Text(title).font(.caption.weight(.medium))
            Spacer(minLength: 0)
            Toggle(title, isOn: selected).labelsHidden().toggleStyle(.switch).controlSize(.mini)
        }.padding(7)
            .background(selected.wrappedValue ? Color.indigo.opacity(0.12) : Color.secondary.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.indigo.opacity(0.25)))
            .contentShape(Rectangle())
    }
}

private struct CalendarSyncSettings: View {
    let service: ReminderService
    @ObservedObject var sync: CalendarReminderSync
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Calendar sync", systemImage: "calendar").font(.subheadline.bold())
            Text("Mac Calendar aur Reminders ke selected sources automatically refresh hote hain. Google Calendar ke liye macOS Internet Accounts mein Google account enable karein.")
                .font(.caption).foregroundStyle(.secondary)
            if !sync.eventAccess {
                Button("Allow calendar access") { Task { await sync.request(.event); await service.syncCalendars(force: true) } }
            }
            if !sync.reminderAccess {
                Button("Allow Reminders access") { Task { await sync.request(.reminder); await service.syncCalendars(force: true) } }
            }
            ForEach(sync.sources) { source in
                Toggle(source.title, isOn: Binding(get: { sync.selected.contains(source.id) },
                                                   set: { _ in service.toggleCalendarSource(source.id) }))
                    .toggleStyle(.switch).font(.caption)
            }
            Button("Sync now") { Task { await service.syncCalendars(force: true) } }.disabled(sync.busy || sync.selected.isEmpty)
            if !sync.status.isEmpty { Text(sync.status).font(.caption).foregroundStyle(.secondary) }
            Text("Imported items read only hain. Edit ya complete source app mein karein.")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).modifier(GlassCard(tint: .blue))
            .task { sync.refreshSources(); await service.syncCalendars(force: true) }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in sync.refreshSources() }
    }
}
