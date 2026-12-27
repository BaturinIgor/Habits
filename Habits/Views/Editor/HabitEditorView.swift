import SwiftUI
import UIKit

struct HabitEditorView: View {
    @Environment(HabitStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    private let original: Habit?
    @State private var draft: Habit
    @State private var hasEndDate: Bool
    @State private var endDate: Date
    @State private var hasReminder: Bool
    @State private var reminderDate: Date
    @State private var showingNewGroup = false
    @State private var newGroupName = ""
    @State private var confirmDelete = false
    @State private var frequency: Frequency
    @State private var customDays: Set<Int>
    @State private var customRepeat: Bool
    @State private var repeatCount: Int
    @State private var repeatInterval: Int
    @State private var paywallFeature: ProFeature?
    @State private var showingVoice = false
    @State private var timesPerWeek: Int
    @State private var intervalDays: Int
    @State private var partOfDay: PartOfDay
    @State private var hasTarget: Bool
    @State private var target: Int
    @State private var unit: String
    @State private var isPaused: Bool
    /// Пауза уже стояла при открытии: без Pro её всё равно можно снять.
    @State private var pauseWasActive = false
    @State private var pausedUntil: Date
    @State private var minimumVersion: String
    @State private var chainAfter: UUID?
    /// Бросаю: счётчик дней без привычки вместо расписания и отметок.
    @State private var isQuit: Bool
    @State private var quitSince: Date
    @State private var dailyCost: String
    /// Apple Health (Pro).
    @State private var healthMetric: HealthLink.Metric?
    @State private var healthGoal: Double
    /// Таймер (Pro).
    @State private var hasTimer: Bool
    @State private var timerMinutes: Int
    /// Умное время (KAN-135): напоминание само подстраивается под обычное время отметки.
    @State private var smartTime: Bool
    @FocusState private var nameFocused: Bool

    private enum Frequency: Hashable {
        case daily
        case days
        case weekly
        case everyNDays
        case monthly
        case yearly
        case once
    }

    private let calendar = Calendar.app
    /// Макеты: сразу прокрутить к разделу Apple Health.
    private var scrollToHealth = false
    /// Макеты: сразу прокрутить к разделу напоминания (умное время, KAN-135).
    private var scrollToReminder = false

    init(habit: Habit?) {
        self.init(original: habit, base: habit)
    }

    /// Новая привычка из шаблона.
    init(template: Habit) {
        self.init(original: nil, base: template)
    }

    private init(original: Habit?, base: Habit?) {
        self.original = original
        let base = base ?? Habit(
            icon: .symbol(SymbolCatalog.symbols.randomElement() ?? "star.fill"),
            colorIndex: Int.random(in: 0..<Palette.colors.count)
        )
        let start = Calendar.app.startOfDay(for: base.schedule.startDate)
        _draft = State(initialValue: base)
        _hasEndDate = State(initialValue: base.schedule.endDate != nil)
        _endDate = State(initialValue: base.schedule.endDate
                         ?? Calendar.app.date(byAdding: .day, value: 30, to: start) ?? start)
        _hasReminder = State(initialValue: base.reminder != nil)
        _reminderDate = State(initialValue: (base.reminder ?? ReminderTime(hour: 9, minute: 0)).dateToday)
        let everyDay = base.schedule.weekdays == Weekdays.all
        switch base.schedule.kind {
        case .once: _frequency = State(initialValue: .once)
        case .weekly: _frequency = State(initialValue: .weekly)
        case .repeating: _frequency = State(initialValue: everyDay ? .daily : .days)
        case .everyNDays: _frequency = State(initialValue: .everyNDays)
        case .monthly: _frequency = State(initialValue: .monthly)
        case .yearly: _frequency = State(initialValue: .yearly)
        }
        // В режиме "По дням" выбор начинается с пустого: нажимаешь дни, когда привычка нужна.
        _customDays = State(initialValue: everyDay ? [] : base.schedule.weekdays)
        _customRepeat = State(initialValue: base.repeatCount != nil)
        _repeatCount = State(initialValue: base.repeatCount ?? RepeatRule.standard.count)
        _repeatInterval = State(initialValue: base.repeatInterval ?? RepeatRule.standard.interval)
        _timesPerWeek = State(initialValue: base.schedule.timesPerWeek)
        _intervalDays = State(initialValue: max(2, base.schedule.intervalDays))
        _partOfDay = State(initialValue: base.partOfDay ?? .anytime)
        _hasTarget = State(initialValue: (base.target ?? 0) > 1)
        _target = State(initialValue: max(2, base.target ?? 8))
        _unit = State(initialValue: base.unit ?? "")
        let today = Calendar.app.startOfDay(for: Date())
        let pauseActive = (base.pausedUntil.map { $0 >= today }) ?? false
        _minimumVersion = State(initialValue: base.minimumVersion ?? "")
        // Связка с удалённой или архивной привычкой не показывается в списке и не работает.
        let chainParent = base.chainAfter.flatMap { id in HabitStore.shared.data.activeHabits.first { $0.id == id } }
        _chainAfter = State(initialValue: chainParent?.id)
        _isQuit = State(initialValue: base.quit != nil)
        _quitSince = State(initialValue: base.quit?.since ?? Date())
        _dailyCost = State(initialValue: base.quit?.dailyCost.map { $0.formatted(.number.grouping(.never)) } ?? "")
        _healthMetric = State(initialValue: base.health?.metric)
        _healthGoal = State(initialValue: base.health?.goal ?? HealthLink.Metric.steps.defaultGoal)
        _hasTimer = State(initialValue: (base.timerMinutes ?? 0) > 0)
        _timerMinutes = State(initialValue: base.timerMinutes ?? 10)
        _smartTime = State(initialValue: base.smartTime == true)
        _isPaused = State(initialValue: pauseActive)
        _pauseWasActive = State(initialValue: pauseActive)
        _pausedUntil = State(initialValue: pauseActive ? (base.pausedUntil ?? today)
                             : (Calendar.app.date(byAdding: .day, value: 7, to: today) ?? today))
    }

    private var color: Color { Palette.color(draft.colorIndex) }

    private var canSave: Bool {
        let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return false }
        if !isQuit && frequency == .days && customDays.isEmpty { return false }
        return true
    }

    private var effectiveRepeat: RepeatRule {
        store.data.isPro && customRepeat ? RepeatRule(count: repeatCount, interval: repeatInterval) : .standard
    }

    private var repeatFooter: String {
        let rule = effectiveRepeat
        if rule.count == 0 { return String(localized: "One notification at the chosen time.") }
        let repeats = Fmt.repeats(rule.count, every: rule.interval)
        return String(localized: "If not checked off: \(repeats). Done in the notification stops the repeats.")
    }

    /// «Умное время» есть, когда время отметки ставит сам человек: у Здоровья и слов отметка ставится сама.
    private var canUseSmartTime: Bool { !draft.isWords && healthMetric == nil }

    /// Что сделает умное время с выбранным временем: по отметкам этой привычки.
    private var smartTimeFooter: String {
        guard original != nil else { return String(localized: "The reminder moves closer to when you usually check off the habit.") }
        let samples = SmartTime.samples(for: draft, in: store.data)
        if let suggestion = SmartTime.suggestion(current: ReminderTime(date: reminderDate), samples: samples) {
            return String(localized: "You usually check it off around \(suggestion.typical.text). The reminder will move to \(suggestion.suggested.text).")
        }
        if SmartTime.typicalMinutes(samples) == nil {
            return String(localized: "The reminder moves closer to when you usually check off the habit. It needs about two weeks of check-ins.")
        }
        return String(localized: "The reminder already matches when you usually check off the habit.")
    }

    var body: some View {
        analyticsBody.analyticsScreen(.editor)
    }

    @ViewBuilder private var analyticsBody: some View {
        NavigationStack {
            ScrollViewReader { proxy in
            Form {
                headerSection
                if draft.isWords {
                    wordsSection
                }
                if !draft.isWords {
                    quitSection
                }
                appearanceSection
                if !isQuit {
                    scheduleSection
                    reminderSection.id("reminder")
                    if !draft.isWords {
                        // Apple Health выше цели и таймера: интеграция должна быть заметна (App Review 2.5.1).
                        if HealthSync.isAvailable {
                            healthSection.id("health")
                        }
                        goalSection
                        timerSection
                    }
                    flexibilitySection
                }
                groupSection
                if !isQuit {
                    pauseSection
                }
                if original != nil {
                    dangerSection
                }
            }
            .onAppear {
                guard scrollToHealth || scrollToReminder else { return }
                let target = scrollToHealth ? "health" : "reminder"
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { proxy.scrollTo(target, anchor: .center) }
            }
            }
            .scrollDismissesKeyboard(.interactively)
            .uiTestScreen("editor")
            .appBackground()
            .navigationTitle(original == nil ? String(localized: "New habit") : String(localized: "Edit habit"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .accessibilityIdentifier("editor.cancel")
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button {
                        nameFocused = false
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    } label: {
                        Image(systemName: "keyboard.chevron.compact.down")
                    }
                    .accessibilityLabel("Hide keyboard")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { save() }
                        .fontWeight(.semibold)
                        .disabled(!canSave)
                }
            }
            .designAlert("newGroup", $showingNewGroup)
            .alert("New group", isPresented: $showingNewGroup) {
                TextField("Name", text: $newGroupName)
                Button("Cancel", role: .cancel) { newGroupName = "" }
                Button("Create") {
                    let group = store.addGroup(name: newGroupName)
                    draft.groupID = group.id
                    newGroupName = ""
                }
            }
            .designAlert("deleteHabit", $confirmDelete)
            .alert("Delete habit?", isPresented: $confirmDelete) {
                Button("Delete", role: .destructive) {
                    if let original {
                        store.deleteHabit(original.id)
                    }
                    dismiss()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Its check-in history will be deleted too.")
            }
            .onAppear {
                if original == nil { nameFocused = true }
            }
            .sheet(item: $paywallFeature) { feature in
                PaywallView(highlight: feature, source: feature == .unlimited ? .limit : .feature)
            }
            .sheet(isPresented: $showingVoice) {
                VoiceHabitSheet { apply($0) }
            }
        }
    }

    // MARK: Секции

    private var headerSection: some View {
        Section {
            HStack(spacing: 14) {
                HabitIconView(icon: draft.icon, color: color, size: 58)
                    .animation(.spring(response: 0.35, dampingFraction: 0.7), value: draft.colorIndex)
                TextField("Habit name", text: $draft.name)
                    .font(.title3.weight(.semibold))
                    .focused($nameFocused)
                    .submitLabel(.done)
                if original == nil {
                    Button {
                        nameFocused = false
                        showingVoice = true
                    } label: {
                        Image(systemName: "mic.fill")
                            .font(.title3)
                            .foregroundStyle(color)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Voice input")
                }
            }
            .padding(.vertical, 6)
            TextField("Description or motivation (optional)", text: $draft.details, axis: .vertical)
                .lineLimit(1...4)
        }
    }

    private var wordsLanguage: Binding<String> {
        Binding(get: { draft.wordsLanguage ?? WordLanguage.suggested }, set: { code in
            // Название, придуманное приложением, меняется вместе с языком.
            if let old = draft.wordsLanguage, draft.name == WordLanguage.habitName(old) {
                draft.name = WordLanguage.habitName(code)
            }
            draft.wordsLanguage = code
        })
    }

    private var wordsSection: some View {
        Section {
            Picker("Language to learn", selection: wordsLanguage) {
                ForEach(WordLanguage.codes.filter { $0 != WordLanguage.interface || $0 == draft.wordsLanguage }, id: \.self) { code in
                    Text(WordLanguage.name(code)).tag(code)
                }
            }
            Picker("Level", selection: Binding(get: { draft.wordsLevel ?? 0 }, set: { draft.wordsLevel = $0 })) {
                ForEach(WordLevel.allCases) { level in
                    VStack(alignment: .leading) {
                        Text(level.title)
                        Text(level.subtitle)
                    }
                    .tag(level.rawValue)
                }
            }
            .pickerStyle(.navigationLink)
            Picker("New words a day", selection: Binding(get: { draft.wordsPerDay ?? 10 }, set: { draft.wordsPerDay = $0 })) {
                ForEach(WordPlan.perDayOptions, id: \.self) { count in
                    Text(verbatim: "\(count)").tag(count)
                }
            }
        } header: {
            Text("Words")
        } footer: {
            Text("Tap the habit's circle to open today's cards. New words come in random order from the chosen level. Words you don't know yet come back for review, and the habit is checked off once today's cards are done. You can change the level at any time, learned words are kept.")
        }
    }

    private var appearanceSection: some View {
        Section("Appearance") {
            ColorRow(selection: $draft.colorIndex)
                .listRowInsets(EdgeInsets(top: 12, leading: 0, bottom: 12, trailing: 0))
            NavigationLink {
                IconPickerView(icon: $draft.icon, color: color)
            } label: {
                HStack {
                    Text("Icon")
                    Spacer()
                    HabitIconView(icon: draft.icon, color: color, size: 30)
                }
            }
        }
    }

    private var scheduleSection: some View {
        Section("Schedule") {
            Picker("How often", selection: $frequency.animation(.snappy)) {
                Text("Every day").tag(Frequency.daily)
                Text("Some days").tag(Frequency.days)
                Text("N times a week").tag(Frequency.weekly)
                Text("Every N days").tag(Frequency.everyNDays)
                Text("Once a month").tag(Frequency.monthly)
                Text("Once a year").tag(Frequency.yearly)
                Text("Once").tag(Frequency.once)
            }

            if frequency == .once {
                DatePicker("Date", selection: $draft.schedule.onceDate, displayedComponents: .date)
            } else {
                if frequency == .days {
                    WeekdayPicker(selection: $customDays)
                }
                if frequency == .weekly {
                    Stepper(value: $timesPerWeek, in: 1...6) {
                        LabeledContent("Per week", value: "\(timesPerWeek)")
                    }
                }
                if frequency == .everyNDays {
                    Stepper(value: $intervalDays, in: 2...90) {
                        LabeledContent("Every", value: Fmt.days(intervalDays))
                    }
                }
                DatePicker(
                    frequency == .monthly || frequency == .yearly ? LocalizedStringKey("First time") : LocalizedStringKey("Start"),
                    selection: $draft.schedule.startDate,
                    displayedComponents: .date
                )
                Toggle("End date", isOn: $hasEndDate.animation(.snappy))
                if hasEndDate {
                    DatePicker(
                        "End",
                        selection: $endDate,
                        in: calendar.startOfDay(for: draft.schedule.startDate)...,
                        displayedComponents: .date
                    )
                }
            }
        }
    }

    private var reminderSection: some View {
        Section {
            Toggle(isOn: $hasReminder.animation(.snappy)) {
                Label("Reminder", systemImage: "bell.badge.fill")
            }
            if !hasReminder {
                Picker("Part of day", selection: $partOfDay) {
                    ForEach(PartOfDay.allCases) { part in
                        Text(part.title).tag(part)
                    }
                }
            }
            if hasReminder {
                DatePicker("Time", selection: $reminderDate, displayedComponents: .hourAndMinute)
                if canUseSmartTime {
                    Toggle(isOn: $smartTime.animation(.snappy)) {
                        Label("Smart time", systemImage: "clock.arrow.circlepath")
                    }
                    .accessibilityIdentifier("editor.smartTime")
                }
                if store.data.isPro {
                    Toggle(isOn: $customRepeat.animation(.snappy)) {
                        HStack(spacing: 8) {
                            Text("Custom repeats")
                            ProBadge()
                        }
                    }
                    if customRepeat {
                        Stepper(value: $repeatCount, in: 0...10) {
                            LabeledContent("Repeats", value: "\(repeatCount)")
                        }
                        Picker("Interval", selection: $repeatInterval) {
                            ForEach(RepeatRule.intervals, id: \.self) { minutes in
                                Text("\(minutes) min").tag(minutes)
                            }
                        }
                    }
                } else {
                    lockedRow("Custom repeats", .reminders)
                }
            }
        } header: {
            Text("Notification")
        } footer: {
            if hasReminder {
                if canUseSmartTime && smartTime {
                    Text(smartTimeFooter + "\n" + repeatFooter)
                } else {
                    Text(repeatFooter)
                }
            }
        }
    }

    private var goalSection: some View {
        Section {
            if store.data.isPro {
                Toggle(isOn: $hasTarget.animation(.snappy)) {
                    HStack(spacing: 8) {
                        Text("Daily goal")
                        ProBadge()
                    }
                }
                if hasTarget {
                    Stepper(value: $target, in: 2...100) {
                        LabeledContent("Goal", value: "\(target)")
                    }
                    TextField("Unit, for example glasses", text: $unit)
                }
            } else {
                lockedRow("Daily goal", .goals)
            }
        } footer: {
            Text("For example, 8 glasses of water. Each tap on the circle adds one.")
        }
    }

    private var healthSection: some View {
        Section {
            if store.data.isPro {
                Picker(selection: Binding(get: { healthMetric }, set: { metric in
                    healthMetric = metric
                    if let metric {
                        healthGoal = metric.defaultGoal
                        Task { await HealthSync.shared.requestAccess(for: metric) }
                    }
                })) {
                    Text("None").tag(HealthLink.Metric?.none)
                    ForEach(HealthLink.Metric.allCases) { metric in
                        Label(metric.title, systemImage: metric.symbol).tag(Optional(metric))
                    }
                } label: {
                    HStack(spacing: 8) {
                        Text("Check off by")
                        ProBadge()
                    }
                }
                if let metric = healthMetric {
                    Stepper(value: $healthGoal, in: metric.range, step: metric.step) {
                        LabeledContent("Goal", value: metric.format(healthGoal))
                    }
                }
            } else {
                lockedRow("Apple Health", .health)
            }
        } header: {
            HStack(spacing: 6) {
                HealthIcon(size: 18)
                Text("Apple Health")
            }
        } footer: {
            Text("The habit is checked off by itself when the goal is reached in the Health app: steps, sleep, water, exercise or mindful minutes.")
        }
    }

    private var timerSection: some View {
        Section {
            if store.data.isPro {
                Toggle(isOn: $hasTimer.animation(.snappy)) {
                    HStack(spacing: 8) {
                        Text("Timer")
                        ProBadge()
                    }
                }
                if hasTimer {
                    Stepper(value: $timerMinutes, in: 1...180) {
                        LabeledContent("Duration", value: String(localized: "\(timerMinutes) min"))
                    }
                }
            } else {
                lockedRow("Timer", .timer)
            }
        } footer: {
            Text("Tap the circle to start the timer. It counts down on the Lock Screen and checks the habit off when time is up.")
        }
    }

    private var quitSection: some View {
        Section {
            Toggle(isOn: $isQuit.animation(.snappy)) {
                Label("I'm quitting this habit", systemImage: "nosign")
            }
            if isQuit {
                DatePicker("Without it since", selection: $quitSince, in: ...Date())
                if store.data.isPro {
                    HStack(spacing: 8) {
                        Text("Spent a day")
                        ProBadge()
                        Spacer()
                        TextField("0", text: $dailyCost)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 120)
                        Text(Locale.current.currency?.identifier ?? "")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    lockedRow("Money saved", .quitMoney)
                }
            }
        } footer: {
            if isQuit {
                Text("Instead of daily check-ins you'll see how many days you've been without it. If you slip, the count starts again, but your record is kept.")
            } else {
                Text("For bad habits: smoking, sweets, alcohol, scrolling.")
            }
        }
    }

    private var flexibilitySection: some View {
        Section {
            TextField("Minimum version, for example 5 squats", text: $minimumVersion)
            Picker("After habit", selection: $chainAfter) {
                Text("None").tag(UUID?.none)
                ForEach(store.data.activeHabits.filter { $0.id != draft.id && (!$0.isLocked || $0.id == chainAfter) }) { habit in
                    Text(habit.name).tag(Optional(habit.id))
                }
            }
        } header: {
            Text("Hard days and chains")
        } footer: {
            Text("The minimum version counts as done and keeps your streak. A chained habit reminds you right after you check off the one before it.")
        }
    }

    /// Без Pro начатую паузу можно закончить или сократить, но не продлить.
    private var pauseRange: ClosedRange<Date> {
        let today = calendar.startOfDay(for: Date())
        guard !store.data.isPro, let until = draft.pausedUntil else { return today...Date.distantFuture }
        return today...max(today, calendar.startOfDay(for: until))
    }

    private var pauseSection: some View {
        Section {
            if store.data.isPro || pauseWasActive {
                Toggle(isOn: $isPaused.animation(.snappy)) {
                    HStack(spacing: 8) {
                        Text("Pause")
                        ProBadge()
                    }
                }
                if isPaused {
                    DatePicker("Until", selection: $pausedUntil, in: pauseRange, displayedComponents: .date)
                }
            } else {
                lockedRow("Pause", .pause)
            }
        } footer: {
            Text("During a pause the habit is hidden and sends no reminders, and your streak is kept.")
        }
    }

    private func lockedRow(_ title: LocalizedStringKey, _ feature: ProFeature) -> some View {
        Button {
            paywallFeature = feature
        } label: {
            HStack(spacing: 8) {
                Text(title)
                    .foregroundStyle(Color.primary)
                ProBadge()
                Spacer()
                Image(systemName: "lock.fill")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var groupSection: some View {
        Section {
            Picker("Group", selection: $draft.groupID) {
                Text("No group").tag(UUID?.none)
                ForEach(store.data.availableGroups(for: original ?? draft)) { group in
                    Text(group.name).tag(Optional(group.id))
                }
            }
            Button {
                showingNewGroup = true
            } label: {
                Label("New group", systemImage: "folder.badge.plus")
            }
            if FamilySync.isAvailable, let groupID = draft.groupID, let group = store.data.group(groupID) {
                NavigationLink {
                    GroupDetailView(groupID: groupID)
                } label: {
                    Label(
                        group.family == nil ? String(localized: "Share with family") : String(localized: "Family"),
                        systemImage: "person.2.fill"
                    )
                }
            }
        } header: {
            Text("Group")
        } footer: {
            if FamilySync.isAvailable && draft.groupID == nil {
                Text("Put the habit in a group to share it with your family.")
            }
        }
    }

    private var dangerSection: some View {
        Section {
            Button {
                if let original {
                    if original.isArchived {
                        guard store.unarchive(original.id) else {
                            paywallFeature = .unlimited
                            return
                        }
                    } else {
                        store.setArchived(original.id, true)
                    }
                }
                dismiss()
            } label: {
                Label(draft.isArchived ? String(localized: "Restore from archive") : String(localized: "Move to archive"), systemImage: "archivebox")
            }
            Button(role: .destructive) {
                confirmDelete = true
            } label: {
                Label("Delete habit", systemImage: "trash")
                    .foregroundStyle(.red)
            }
        } footer: {
            Text("An archived habit is hidden from the Today screen and sends no notifications, but its history is kept.")
        }
    }

    // MARK: Голосовой ввод

    /// Заполняет поля из распознанной фразы. Остальные настройки остаются как были.
    private func apply(_ voice: VoiceHabit) {
        withAnimation(.snappy) {
            draft.name = voice.name
            if voice.hasSchedule {
                let schedule = voice.schedule
                draft.schedule.startDate = schedule.startDate
                draft.schedule.onceDate = schedule.onceDate
                switch schedule.kind {
                case .once:
                    frequency = .once
                case .weekly:
                    frequency = .weekly
                    timesPerWeek = schedule.timesPerWeek
                case .everyNDays:
                    frequency = .everyNDays
                    intervalDays = schedule.intervalDays
                case .monthly:
                    frequency = .monthly
                case .yearly:
                    frequency = .yearly
                case .repeating:
                    if schedule.weekdays == Weekdays.all {
                        frequency = .daily
                    } else {
                        frequency = .days
                        customDays = schedule.weekdays
                    }
                }
            }
            if let reminder = voice.reminder {
                hasReminder = true
                reminderDate = reminder.dateToday
            }
        }
    }

    // MARK: Сохранение

    private func save() {
        var habit = draft
        if isQuit {
            saveQuit(habit)
            return
        }
        habit.quit = nil
        if store.data.isPro {
            habit.health = healthMetric.map { HealthLink(metric: $0, goal: healthGoal) }
            habit.timerMinutes = hasTimer && !habit.isWords ? timerMinutes : nil
        }
        switch frequency {
        case .daily:
            habit.schedule.kind = .repeating
            habit.schedule.weekdays = Weekdays.all
        case .days:
            habit.schedule.kind = .repeating
            habit.schedule.weekdays = customDays
        case .weekly:
            habit.schedule.kind = .weekly
            habit.schedule.weekdays = Weekdays.all
        case .everyNDays:
            habit.schedule.kind = .everyNDays
            habit.schedule.weekdays = Weekdays.all
        case .monthly:
            habit.schedule.kind = .monthly
            habit.schedule.weekdays = Weekdays.all
        case .yearly:
            habit.schedule.kind = .yearly
            habit.schedule.weekdays = Weekdays.all
        case .once:
            habit.schedule.kind = .once
        }
        habit.schedule.timesPerWeek = timesPerWeek
        habit.schedule.intervalDays = intervalDays
        let cleanMinimum = minimumVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        habit.minimumVersion = cleanMinimum.isEmpty ? nil : cleanMinimum
        habit.chainAfter = chainAfter
        habit.partOfDay = partOfDay
        if store.data.isPro {
            let cleanUnit = unit.trimmingCharacters(in: .whitespacesAndNewlines)
            habit.target = hasTarget ? target : nil
            habit.unit = hasTarget && !cleanUnit.isEmpty ? cleanUnit : nil
        }
        if store.data.isPro || pauseWasActive {
            if isPaused {
                let today = calendar.startOfDay(for: Date())
                let wasActive = draft.pausedUntil.map { $0 >= today } ?? false
                habit.pausedFrom = wasActive ? (draft.pausedFrom ?? today) : today
                habit.pausedUntil = calendar.startOfDay(for: pausedUntil)
            } else {
                habit.pausedFrom = nil
                habit.pausedUntil = nil
            }
        }
        habit.name = habit.name.trimmingCharacters(in: .whitespacesAndNewlines)
        habit.details = habit.details.trimmingCharacters(in: .whitespacesAndNewlines)
        habit.schedule.startDate = calendar.startOfDay(for: habit.schedule.startDate)
        habit.schedule.onceDate = calendar.startOfDay(for: habit.schedule.onceDate)
        if habit.schedule.kind != .once && hasEndDate {
            habit.schedule.endDate = max(calendar.startOfDay(for: endDate), habit.schedule.startDate)
        } else {
            habit.schedule.endDate = nil
        }
        habit.reminder = hasReminder ? ReminderTime(date: reminderDate) : nil
        habit.smartTime = hasReminder && smartTime && !habit.isWords && habit.health == nil ? true : nil
        if store.data.isPro {
            habit.repeatCount = customRepeat ? repeatCount : nil
            habit.repeatInterval = customRepeat ? repeatInterval : nil
        }
        store.upsert(habit, source: .editor)
        if habit.reminder != nil {
            Task {
                await NotificationPlanner.requestAuthorizationIfNeeded()
                await store.reschedule()
            }
        }
        dismiss()
    }
}

// MARK: - Бросаю

extension HabitEditorView {
    /// Привычка, которую бросают: без расписания, напоминаний, цели и паузы.
    fileprivate func saveQuit(_ base: Habit) {
        var habit = base
        var quit = habit.quit ?? QuitInfo(startedAt: quitSince)
        if quit.since != quitSince {
            quit.since = quitSince
            // Пока срывов не было, начало и текущий период совпадают.
            if quit.relapses.isEmpty || quitSince < quit.startedAt { quit.startedAt = quitSince }
        }
        if store.data.isPro {
            let clean = dailyCost.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
            quit.dailyCost = Double(clean).flatMap { $0 > 0 ? $0 : nil }
        }
        habit.quit = quit
        habit.name = habit.name.trimmingCharacters(in: .whitespacesAndNewlines)
        habit.details = habit.details.trimmingCharacters(in: .whitespacesAndNewlines)
        habit.reminder = nil
        habit.target = nil
        habit.unit = nil
        habit.pausedFrom = nil
        habit.pausedUntil = nil
        habit.chainAfter = nil
        habit.minimumVersion = nil
        habit.health = nil
        habit.timerMinutes = nil
        habit.smartTime = nil
        store.upsert(habit, source: .editor)
        dismiss()
    }
}

// MARK: - Выбор дней недели

struct WeekdayPicker: View {
    @Binding var selection: Set<Int>

    private var summary: String {
        if selection.isEmpty { return String(localized: "Tap the days when the habit should be done") }
        let days = Weekdays.ordered.filter { selection.contains($0) }.map(Weekdays.short).joined(separator: ", ")
        return String(localized: "Days: \(days)")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                ForEach(Weekdays.ordered, id: \.self) { weekday in
                    let isOn = selection.contains(weekday)
                    Text(Weekdays.short(weekday))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isOn ? Color.white : Color.primary)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background {
                            Circle()
                                .fill(isOn ? AnyShapeStyle(Color.accentColor.gradient) : AnyShapeStyle(.fill.tertiary))
                        }
                        .contentShape(Circle())
                        .onTapGesture {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                                if isOn { selection.remove(weekday) } else { selection.insert(weekday) }
                            }
                        }
                        .sensoryFeedback(.selection, trigger: isOn)
                        .accessibilityLabel(Weekdays.full(weekday))
                        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
                }
            }
            HStack(spacing: 8) {
                preset("Weekdays", Weekdays.workdays)
                preset("Weekends", Weekdays.weekend)
                Spacer(minLength: 0)
            }
            Text(summary)
                .font(.footnote)
                .foregroundStyle(selection.isEmpty ? Color.orange : Color.secondary)
                .contentTransition(.opacity)
        }
        .padding(.vertical, 4)
    }

    private func preset(_ title: LocalizedStringKey, _ days: Set<Int>) -> some View {
        let active = selection == days
        return Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(active ? Color.accentColor : Color.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background {
                Capsule().fill(active ? AnyShapeStyle(Color.accentColor.opacity(0.15)) : AnyShapeStyle(.fill.quaternary))
            }
            .contentShape(Capsule())
            .onTapGesture {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { selection = days }
            }
            .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - Выбор цвета

struct ColorRow: View {
    @Binding var selection: Int

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 12) {
                ForEach(Palette.colors.indices, id: \.self) { index in
                    let isSelected = index == selection
                    Circle()
                        .fill(Palette.colors[index].gradient)
                        .frame(width: 34, height: 34)
                        .overlay {
                            if isSelected {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 14, weight: .heavy))
                                    .foregroundStyle(.white)
                            }
                        }
                        .padding(3)
                        .overlay {
                            Circle()
                                .strokeBorder(Palette.colors[index], lineWidth: isSelected ? 2.5 : 0)
                        }
                        .scaleEffect(isSelected ? 1.08 : 1)
                        .onTapGesture {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.65)) { selection = index }
                        }
                        .sensoryFeedback(.selection, trigger: isSelected)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(Palette.names[index % Palette.names.count]))
                        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                }
            }
            .padding(.vertical, 4)
        }
        .contentMargins(.horizontal, 20, for: .scrollContent)
        .scrollIndicators(.hidden)
    }
}

extension HabitEditorView {
    /// Макеты (DesignGallery): открыть редактор сразу на разделе Apple Health.
    func scrollingToHealth() -> Self {
        var copy = self
        copy.scrollToHealth = true
        return copy
    }

    /// Макеты (DesignGallery): открыть редактор сразу на разделе напоминания.
    func scrollingToReminder() -> Self {
        var copy = self
        copy.scrollToReminder = true
        return copy
    }
}
