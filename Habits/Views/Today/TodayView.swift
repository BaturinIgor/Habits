import Combine
import SwiftUI
import UIKit
import UserNotifications

extension View {
    /// Строка списка без фона и разделителей, с отступами как у карточек.
    func plainRow(top: CGFloat = 5, bottom: CGFloat = 5, horizontal: CGFloat = 16) -> some View {
        listRowInsets(EdgeInsets(top: top, leading: horizontal, bottom: bottom, trailing: horizontal))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }
}

/// Потянуть список вниз: сразу забрать изменения родных из iCloud и данные Apple Health.
/// Только если есть семейные группы или привычки с Apple Health, иначе тянуть нечего.
private struct FamilyRefresh: ViewModifier {
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content.refreshable {
                await FamilySync.shared.syncAll()
                await HealthSync.shared.sync()
            }
        } else {
            content
        }
    }
}

struct TodayView: View {
    @Environment(HabitStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selectedDay: Date = Calendar.app.startOfDay(for: Date())
    @State private var anchorToday: Date = Calendar.app.startOfDay(for: Date())
    @State private var path: [UUID] = []
    @State private var groupFilter: UUID?
    @State private var showingCatalog = false
    @State private var wordsHabit: Habit?
    @State private var timerHabit: Habit?
    @State private var shownRecap: Recap?
    /// Неделя, месяц и год, итоги которых уже закрыли на «Сегодня».
    @AppStorage("weeklyRecapDismissed") private var recapDismissed = ""
    @AppStorage("monthlyRecapDismissed") private var monthRecapDismissed = ""
    @AppStorage("yearlyRecapDismissed") private var yearRecapDismissed = ""
    @State private var showingPaywall = false
    /// KAN-125: новогоднее предложение. Крестик прячет карточку до конца акции (ключ с кодом акции).
    @State private var showingOfferPaywall = false
    @AppStorage("newYearOfferDismissed") private var offerDismissed = ""
    @State private var editingHabit: Habit?
    @State private var templateHabit: Habit?
    @State private var noteTarget: NoteTarget?
    @State private var habitToDelete: Habit?
    @State private var showingProfile = false
    @State private var showingSparks = false
    @State private var showingPet = false
    @State private var showingMoodJournal = false
    @State private var moodDay: MoodDay?
    @State private var showingFreeChoice = false
    @Namespace private var zoom

    private var calendar: Calendar { .app }
    private var isToday: Bool { calendar.isDateInToday(selectedDay) }
    private var isFuture: Bool { selectedDay > calendar.startOfDay(for: Date()) }
    private var dayKey: String { DayKey.make(selectedDay) }

    /// Привычки, которые человек бросает: счётчики дней показываем только на сегодня.
    private var quitHabits: [Habit] {
        guard isToday else { return [] }
        let all = store.data.usableHabits.filter(\.isQuit)
        guard let groupFilter, store.data.group(groupFilter) != nil else { return all }
        return all.filter { $0.groupID == groupFilter }
    }

    /// Итоги прошлого периода для карточки на «Сегодня». Считаются в `.task`, а не в `body`:
    /// в начале января это целый год отметок.
    @State private var bannerRecap: Recap?
    /// День и закрытые итоги, для которых карточка уже посчитана.
    @State private var bannerContext: String?

    private var recapDismissedKeys: [Recap.Period: String] {
        [.week: recapDismissed, .month: monthRecapDismissed, .year: yearRecapDismissed]
    }

    private var bannerContextKey: String {
        "\(DayKey.make(anchorToday))|\(recapDismissed)|\(monthRecapDismissed)|\(yearRecapDismissed)"
    }

    /// Пересчитать карточку итогов, когда сменился день, данные или её закрыли.
    private var bannerTaskID: String {
        "\(bannerContextKey)|\(store.revision)"
    }

    private func updateBannerRecap() async {
        let context = bannerContextKey
        let dismissed = recapDismissedKeys
        let now = Date()
        // Без кандидатов (большая часть дней) ничего не считаем и не копируем данные.
        guard !Recap.bannerCandidates(dismissed: dismissed, now: now).isEmpty else {
            bannerRecap = nil
            bannerContext = context
            return
        }
        // Карточка уже есть и поменялись только данные (отметки сегодня, на прошлый период
        // почти не влияют): ждём паузы в касаниях, новая отметка отменит эту задачу.
        // Первый расчёт, например после загрузки данных, идёт сразу.
        if bannerContext == context, bannerRecap != nil {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
        }
        let data = store.data
        let recap = await Task.detached(priority: .userInitiated) {
            Recap.banner(in: data, dismissed: dismissed, now: now)
        }.value
        guard !Task.isCancelled else { return }
        bannerContext = context
        if recap != bannerRecap {
            withAnimation { bannerRecap = recap }
        }
    }

    /// Что из карточек сегодня вообще есть. Какая из них стоит над списком, решает `TodayCards`.
    private var cardCandidates: Set<TodayCard> {
        guard isToday else { return [] }
        var result: Set<TodayCard> = []
        let firstDay = OnboardingPlan.firstDay(store.data)
        if firstDay != nil && !store.data.habits.isEmpty { result.insert(.firstDay) }
        if store.data.needsFreeChoice { result.insert(.proEnded) }
        if streakRepair != nil { result.insert(.streakRepair) }
        if bannerRecap != nil { result.insert(.recap) }
        // Пока активна карточка первого дня (KAN-169), акцию и челлендж не показываем: первый день важнее.
        if firstDay == nil {
            if NewYearChallenge.isCardShown(store.data) { result.insert(.challenge) }
            if offerDismissed != NewYearOffer.code && NewYearOffer.isShown(isPro: store.data.isPro) {
                result.insert(.offer)
            }
        }
        return result
    }

    @ViewBuilder
    private func cardRow(_ card: TodayCard) -> some View {
        switch card {
        case .firstDay:
            if let firstDay = OnboardingPlan.firstDay(store.data) {
                FirstDayCard(state: firstDay)
                    .plainRow(top: 2, bottom: 4)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        case .proEnded:
            ProEndedCard { showingFreeChoice = true }
                .plainRow(top: 4, bottom: 6)
        case .streakRepair:
            if let item = streakRepair {
                StreakRepairCard(habit: item.0, repair: item.1, showName: true)
                    .plainRow(top: 4, bottom: 6)
            }
        case .recap:
            if let recap = bannerRecap {
                RecapBanner(recap: recap) {
                    shownRecap = recap
                } onClose: {
                    withAnimation {
                        dismissRecap(recap)
                        bannerRecap = nil
                    }
                }
                .plainRow(top: 4, bottom: 6)
            }
        case .challenge:
            NewYearChallengeCard(state: NewYearChallenge.state(store.data)) {
                DeepLink.shared.challenge = true
            }
            .plainRow(top: 4, bottom: 6)
        case .offer:
            NewYearOfferBanner {
                showingOfferPaywall = true
            } onClose: {
                withAnimation { offerDismissed = NewYearOffer.code }
            }
            .plainRow(top: 4, bottom: 6)
        }
    }

    private func dismissRecap(_ recap: Recap) {
        switch recap.period {
        case .week: recapDismissed = recap.key
        case .month: monthRecapDismissed = recap.key
        case .year: yearRecapDismissed = recap.key
        }
    }

    /// Первая привычка, чью вчерашнюю серию можно вернуть за искры.
    private var streakRepair: (Habit, (day: String, streak: Int))? {
        for habit in store.data.trackedHabits {
            if let repair = store.streakRepair(for: habit) { return (habit, repair) }
        }
        return nil
    }

    private var visibleHabits: [Habit] {
        let all = store.data.habits(on: selectedDay)
        guard let groupFilter, store.data.group(groupFilter) != nil else { return all }
        return all.filter { $0.groupID == groupFilter }
    }

    var body: some View {
        analyticsBody.analyticsScreen(.today)
    }

    @ViewBuilder private var analyticsBody: some View {
        FoldSplit(path: $path, exists: { store.habit($0) != nil }) { wide in
            dayList(wide: wide)
        } detail: { id in
            HabitDetailView(habitID: id)
                .zoomTransition(sourceID: id, in: zoom)
        } placeholder: {
            dayOverview
        }
        #if DEBUG
        // Снимки iPhone Duo: сразу открыть привычку.
        .task { if TestMode.has("-design-open") { path = [UITestSupport.id(1)] } }
        #endif
        .sheet(isPresented: $showingCatalog) {
            HabitCatalogView()
        }
        .fullScreenCover(item: $wordsHabit) { habit in
            WordsSessionView(habitID: habit.id)
        }
        .sheet(item: $timerHabit) { habit in
            HabitTimerView(habit: habit)
        }
        .sheet(item: $shownRecap) { recap in
            RecapView(recap: recap)
        }
        .sheet(isPresented: $showingMoodJournal) {
            MoodJournalView()
        }
        .sheet(item: $moodDay) { day in
            MoodEntryEditor(dayKey: day.key)
        }
        .sheet(isPresented: $showingPaywall) {
            PaywallView(highlight: .unlimited, source: .limit)
        }
        .sheet(isPresented: $showingFreeChoice) {
            FreeHabitsView()
        }
        .sheet(isPresented: $showingOfferPaywall) {
            PaywallView(source: .newYearOffer)
        }
        .sheet(isPresented: $showingProfile) {
            ProfileView()
        }
        .sheet(isPresented: $showingSparks) {
            SparksView()
        }
        .sheet(isPresented: $showingPet) {
            PetView()
        }
        .sheet(item: $editingHabit) { habit in
            HabitEditorView(habit: habit)
        }
        .sheet(item: $templateHabit) { habit in
            HabitEditorView(template: habit)
        }
        .sheet(item: $noteTarget) { target in
            NoteEditorView(target: target)
        }
        .alert(
            "Delete habit?",
            isPresented: Binding(
                get: { habitToDelete != nil },
                set: { if !$0 { habitToDelete = nil } }
            ),
            presenting: habitToDelete
        ) { habit in
            Button("Delete", role: .destructive) {
                withAnimation { store.deleteHabit(habit.id) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Its check-in history will be deleted too.")
        }
    }

    /// Правая половина широкого экрана, пока привычка не открыта: питомец, карточки дня и настроение.
    private var dayOverview: some View {
        ScrollView {
            VStack(spacing: 14) {
                if store.data.wallet.pet != nil && isToday {
                    PetCard { showingPet = true }
                }
                ForEach(TodayCards.layout(cardCandidates, large: typeSize.isAccessibilitySize).below, id: \.self) { cardRow($0) }
                if showsMood { moodCard }
                WeekChartCard(days: Stats.lastDays(7, in: store.data))
            }
            .padding(16)
        }
        .scrollIndicators(.hidden)
        .background(AppBackground())
    }

    private var showsMood: Bool {
        !isFuture && store.data.settings.moodCard && !store.data.habits.isEmpty
    }

    private var moodCard: some View {
        MoodCard(dayKey: dayKey, isToday: isToday) {
            showingMoodJournal = true
        } edit: {
            moodDay = MoodDay(key: dayKey)
        }
    }

    /// Список дня. На широком экране питомец, нижние карточки и настроение стоят справа (`dayOverview`).
    private func dayList(wide: Bool) -> some View {
        List {
            WeekStrip(selected: $selectedDay)
                .plainRow(top: 4, bottom: 6, horizontal: 0)

            DayProgressCard(progress: progress, isFuture: isFuture, celebrate: isToday)
                .plainRow(top: 6, bottom: 6)

            // 1.9: над списком привычек одна карточка, самая важная. Остальные идут под списком,
            // иначе при акции, челлендже и итогах сами привычки уезжали за нижний край экрана.
            let layout = TodayCards.layout(cardCandidates, large: typeSize.isAccessibilitySize)
            if let top = layout.top {
                cardRow(top)
            }

            // При крупном шрифте питомец занимает полэкрана: он идёт под списком, как остальные карточки.
            if !wide && store.data.wallet.pet != nil && isToday && !typeSize.isAccessibilitySize {
                PetCard { showingPet = true }
                    .plainRow(top: 4, bottom: 6)
            }

            if !store.data.groups.isEmpty {
                GroupFilterBar(selection: $groupFilter)
                    .plainRow(top: 4, bottom: 4, horizontal: 0)
            }

            if !store.data.settings.gestureHintShown && !visibleHabits.isEmpty && !isFuture {
                GestureHint {
                    withAnimation { store.updateSettings { $0.gestureHintShown = true } }
                }
                .plainRow(top: 2, bottom: 2)
            }

            content(wide: wide)

            if !wide {
                ForEach(layout.below, id: \.self) { cardRow($0) }
            }

            if !wide && store.data.wallet.pet != nil && isToday && typeSize.isAccessibilitySize {
                PetCard { showingPet = true }
                    .plainRow(top: 4, bottom: 6)
            }

            if !wide && showsMood {
                moodCard.plainRow(top: 10, bottom: 6)
            }

            quitSection
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollIndicators(.hidden)
        .background(AppBackground())
        .modifier(FamilyRefresh(enabled: (FamilySync.isAvailable && store.data.groups.contains { $0.family != nil })
                                || (HealthSync.isAvailable && store.data.isPro && store.data.activeHabits.contains { $0.health != nil })))
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { rollOverDay() }
        }
        .task(id: bannerTaskID) { await updateBannerRecap() }
        // Виджет «Слово дня» (zenhab://words): открыть занятие по словам.
        .onChange(of: DeepLink.shared.words, initial: true) { _, requested in
            guard requested else { return }
            DeepLink.shared.words = false
            if let habit = WordOfDay.habit(in: store.data) { wordsHabit = habit }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
            rollOverDay()
        }
        .navigationTitle(isToday ? String(localized: "Today") : Fmt.relativeDay(selectedDay))
        .overlay { SnowOverlay() }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    showingProfile = true
                } label: {
                    AvatarView(reward: Rewards.avatar(store.data.settings.avatarID), size: 30)
                }
                .accessibilityLabel("Profile")
            }
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    showingSparks = true
                } label: {
                    SparkBadge(amount: store.economy.balance)
                }
                .accessibilityLabel("Sparks")
            }
            if !isToday {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Today") {
                        withAnimation(.snappy) {
                            selectedDay = calendar.startOfDay(for: Date())
                        }
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    addHabit()
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("New habit")
                .accessibilityIdentifier("today.add")
            }
        }
    }

    /// После полуночи переключаемся на новый день, если был открыт "сегодня".
    private func rollOverDay() {
        let today = calendar.startOfDay(for: Date())
        guard today != anchorToday else { return }
        if calendar.isDate(selectedDay, inSameDayAs: anchorToday) {
            selectedDay = today
        }
        anchorToday = today
    }

    private var progress: DayProgress {
        let p = Stats.day(selectedDay, in: store.data)
        guard groupFilter != nil else { return p }
        let ids = Set(visibleHabits.map(\.id))
        var done = 0
        var total = 0
        for habit in store.data.habits(on: selectedDay) where ids.contains(habit.id) {
            let status = store.data.status(habit.id, day: dayKey)
            if habit.schedule.kind == .weekly && status != .done { continue }
            if status == .done { done += 1; total += 1 } else if status == nil { total += 1 }
        }
        return DayProgress(date: p.date, done: done, total: total)
    }

    /// Добавление привычки с учётом лимита бесплатной версии.
    private func addHabit(template: Habit? = nil) {
        guard store.data.canAddHabit else {
            showingPaywall = true
            return
        }
        if let template {
            templateHabit = template
        } else {
            showingCatalog = true
        }
    }

    @ViewBuilder
    private func content(wide: Bool) -> some View {
        let habits = visibleHabits
        if habits.isEmpty {
            Group {
                if store.data.activeHabits.isEmpty {
                    VStack(spacing: 4) {
                        EmptyStateView(
                            systemImage: "sparkles",
                            title: "Let's start with your first habit",
                            message: "Pick a template or create your own.",
                            buttonTitle: "Add habit",
                            action: { addHabit() }
                        )
                        TemplatesGrid { addHabit(template: $0) }
                    }
                } else if quitHabits.isEmpty {
                    EmptyStateView(
                        systemImage: "sun.max.fill",
                        title: "Free day",
                        message: "No habits are planned for this day."
                    )
                }
            }
            .plainRow()
        } else {
            let sections = todaySections(habits, data: store.data, day: dayKey)
            ForEach(sections) { section in
                Section {
                    // Каждая часть - отдельный ForEach со своим onMove: перетащить можно
                    // только внутри части, поэтому строка не "отпрыгивает" после отпускания.
                    ForEach(moveGroups(section.habits)) { group in
                        ForEach(group.habits) { habit in
                            row(for: habit, wide: wide)
                                .moveDisabled(!group.movable)
                        }
                        .onMove { source, destination in
                            guard group.movable else { return }
                            move(group.habits, from: source, to: destination)
                        }
                    }
                } header: {
                    if !section.title.isEmpty {
                        Text(section.title)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .textCase(.uppercase)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var quitSection: some View {
        let habits = quitHabits
        if !habits.isEmpty {
            Section {
                ForEach(habits) { habit in
                    QuitCard(habit: habit, showMoney: store.data.isPro) { path = [habit.id] }
                        .plainRow()
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button {
                                habitToDelete = habit
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                            .tint(.red)
                            Button {
                                editingHabit = habit
                            } label: {
                                Label("Edit", systemImage: "pencil")
                            }
                            .tint(.gray)
                        }
                }
            } header: {
                Text("Quitting")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
            }
        }
    }

    private struct MoveGroup: Identifiable {
        let id: String
        let habits: [Habit]
        let movable: Bool
    }

    /// Делит секцию (она уже в порядке показа) на подряд идущие части, внутри которых
    /// порядок задаётся вручную. Привычки с напоминанием в режиме "по времени" не двигаются,
    /// а при "отмеченные внизу" неотмеченные и отмеченные двигаются каждая в своей части.
    private func moveGroups(_ habits: [Habit]) -> [MoveGroup] {
        let settings = store.data.settings
        var groups: [MoveGroup] = []
        var current: [Habit] = []
        var currentKey: (zone: Bool, movable: Bool)?
        func flush() {
            guard let key = currentKey, !current.isEmpty else { return }
            groups.append(MoveGroup(id: "\(groups.count)-\(key.zone)-\(key.movable)", habits: current, movable: key.movable))
            current = []
        }
        for habit in habits {
            let zone = settings.doneToBottom && store.data.status(habit.id, day: dayKey) != nil
            let movable = !(settings.homeLayout != .partsOfDay && habit.reminder != nil)
            if let key = currentKey, key.zone == zone, key.movable == movable {
                current.append(habit)
            } else {
                flush()
                currentKey = (zone, movable)
                current = [habit]
            }
        }
        flush()
        return groups
    }

    private func move(_ habits: [Habit], from source: IndexSet, to destination: Int) {
        var ids = habits.map(\.id)
        ids.move(fromOffsets: source, toOffset: destination)
        store.applyManualOrder(ids)
    }

    /// Прогресс по Apple Health за сегодня: "6 240/10 000".
    private func healthText(for habit: Habit) -> String? {
        guard isToday, let link = habit.health, store.data.isPro, HealthSync.isAvailable,
              let value = HealthSync.shared.today[habit.id] else { return nil }
        return link.metric.format(value) + "/" + link.metric.format(link.goal)
    }

    /// Таймер на карточке: идёт (время до конца) или просто длительность.
    private func timerInfo(for habit: Habit, status: CheckStatus?) -> HabitCard.TimerInfo? {
        guard isToday, store.data.isPro, let minutes = habit.timerMinutes, status == nil else { return nil }
        if let running = HabitTimer.shared.running, running.habitID == habit.id {
            return .running(running.start...running.end)
        }
        return .idle(minutes)
    }

    private func row(for habit: Habit, wide: Bool) -> some View {
        let data = store.data
        let status = data.status(habit.id, day: dayKey)
        let hasNote = !data.note(habit.id, day: dayKey).isEmpty
        let target = habit.dailyTarget(isPro: data.isPro)
        let count = data.count(of: habit, day: dayKey)
        let isDone = status == .done
        let canToggle = !isFuture && !habit.isLocked
        let color = Palette.color(habit.colorIndex)
        return HabitCard(
            habit: habit,
            status: status,
            hasNote: hasNote,
            streak: Stats.habit(habit, in: data).currentStreak,
            target: target,
            count: count,
            weekDone: habit.schedule.kind == .weekly ? data.weekDoneCount(habit, weekOf: selectedDay) : nil,
            isMinimum: data.checkIn(habit.id, day: dayKey)?.isMinimum == true,
            chainName: habit.chainAfter.flatMap { id in data.habits.first { $0.id == id }?.name },
            healthText: healthText(for: habit),
            timer: timerInfo(for: habit, status: status),
            canToggle: canToggle,
            isSelected: wide && path.last == habit.id,
            zoom: zoom,
            onOpen: { path = [habit.id] },
            onToggle: {
                // Слова учатся только сегодня: касание открывает карточки, а отметка ставится после них.
                if habit.isWords && isToday && status == nil {
                    wordsHabit = habit
                    return
                }
                // Привычка с таймером: касание открывает таймер, отметка ставится, когда время выйдет.
                if isToday, data.isPro, habit.timerMinutes != nil,
                   status == nil || HabitTimer.shared.isRunning(habit.id) {
                    timerHabit = habit
                    return
                }
                withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) {
                    store.toggleDone(habit.id, on: selectedDay)
                }
            }
        )
        .plainRow()
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button {
                habitToDelete = habit
            } label: {
                Label("Delete", systemImage: "trash")
            }
            .tint(.red)
            Button {
                editingHabit = habit
            } label: {
                Label("Edit", systemImage: "pencil")
            }
            .tint(.gray)
            if canToggle {
                Button {
                    noteTarget = NoteTarget(habitID: habit.id, day: dayKey)
                } label: {
                    Label(hasNote ? String(localized: "Edit note") : String(localized: "Note"), systemImage: "note.text")
                }
                .tint(.blue)
                Button {
                    withAnimation { store.setStatus(status == .skipped ? nil : .skipped, for: habit.id, on: selectedDay) }
                } label: {
                    Label(status == .skipped ? String(localized: "Undo skip") : String(localized: "Skip"), systemImage: "forward.fill")
                }
                .tint(.orange)
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            if canToggle {
                Button {
                    withAnimation { store.setStatus(isDone ? nil : .done, for: habit.id, on: selectedDay, byUser: true) }
                } label: {
                    Label(isDone ? String(localized: "Uncheck") : String(localized: "Mark as done"),
                          systemImage: isDone ? "arrow.uturn.backward" : "checkmark")
                }
                .tint(isDone ? .gray : color)
                if !isDone, let minimum = habit.minimumVersion, !minimum.isEmpty {
                    Button {
                        withAnimation { store.markMinimum(habit.id, on: selectedDay) }
                    } label: {
                        Label(String(localized: "Minimum"), systemImage: "tortoise.fill")
                    }
                    .tint(.mint)
                }
                if target > 1 && count > 0 && !isDone {
                    Button {
                        withAnimation { store.decrement(habit.id, on: selectedDay) }
                    } label: {
                        Label(String(localized: "Minus one"), systemImage: "minus")
                    }
                    .tint(.gray)
                }
            }
        }
    }
}

// MARK: - Подсказка про жесты

struct GestureHint: View {
    var onClose: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "hand.draw.fill")
                .font(.title3)
                .foregroundStyle(Color.accentColor)
            Text("Swipe a card right to check it off, left for more actions. Press and hold to reorder.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Button(action: onClose) {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.tertiary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
        .card(padding: 14, cornerRadius: 20)
    }
}

// MARK: - Первый день (1.7, KAN-169)

/// Карточка первого дня на «Сегодня»: сначала подсказка отметить первую привычку, после отметки — поздравление
/// и предложение включить напоминания (тут, а не на старте, спрашиваем разрешение на уведомления).
struct FirstDayCard: View {
    @Environment(HabitStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize
    let state: OnboardingPlan.FirstDay
    /// Разрешение на уведомления ещё не спрашивали: показываем кнопку «Включить напоминания».
    @State private var canAskNotifications = false

    var body: some View {
        Group {
            switch state {
            case .hint: hint
            case .celebrate: celebration
            }
        }
        .card(padding: 16, cornerRadius: 22)
        .task(id: state) {
            guard state == .celebrate else { return }
            // В макетах — вариант с вопросом о напоминаниях, даже если симулятор уже дал разрешение.
            let status = await NotificationPlanner.authorizationStatus()
            canAskNotifications = TestMode.has("-design") || status == .notDetermined
            UIAccessibility.post(notification: .announcement, argument: String(localized: "First check-in done!"))
        }
        .sensoryFeedback(.success, trigger: state == .celebrate)
    }

    private var hint: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "hand.tap.fill")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(Circle().fill(Color.accentColor.gradient))
                .symbolEffect(.bounce, options: .repeat(2))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("Your first step")
                    .font(.headline)
                Text("Tap the circle next to a habit to check it off. One is enough for today.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("today.firstDay.hint")
    }

    private var celebration: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: "party.popper.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(LinearGradient(
                        colors: [Color(red: 1, green: 0.62, blue: 0.26), Color(red: 0.92, green: 0.23, blue: 0.35)],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    )))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("First check-in done!")
                        .font(.headline)
                    Text(canAskNotifications
                         ? "That's how a streak starts. Want a gentle reminder so you don't forget tomorrow?"
                         : "That's how a streak starts. Come back tomorrow to keep it going.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
            layout {
                if canAskNotifications {
                    Button {
                        Task {
                            await NotificationPlanner.requestAuthorizationIfNeeded()
                            await store.reschedule()
                            close()
                        }
                    } label: {
                        Text("Turn on reminders")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .glassButtonStyle(prominent: true)
                    .accessibilityIdentifier("today.firstDay.reminders")
                }
                Button {
                    close()
                } label: {
                    Text(canAskNotifications ? "Not now" : "Got it")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .glassButtonStyle()
                .accessibilityIdentifier("today.firstDay.close")
            }
        }
        .accessibilityIdentifier("today.firstDay.celebrate")
    }

    private func close() {
        withAnimation { store.updateSettings { $0.firstDayGuide = false } }
    }
}

// MARK: - Фильтр по группам

struct GroupFilterBar: View {
    @Environment(HabitStore.self) private var store
    @Binding var selection: UUID?

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                chip(String(localized: "All"), isOn: selection == nil) { selection = nil }
                ForEach(store.data.sortedGroups) { group in
                    chip(group.name, isOn: selection == group.id) { selection = group.id }
                }
            }
            .padding(.vertical, 2)
        }
        .contentMargins(.horizontal, 16, for: .scrollContent)
        .scrollIndicators(.hidden)
        .sensoryFeedback(.selection, trigger: selection)
    }

    private func chip(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.snappy) { action() }
        } label: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isOn ? Color.white : Color.primary)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background {
                    Capsule().fill(isOn
                                   ? AnyShapeStyle(Color.accentColor.gradient)
                                   : AnyShapeStyle(Color(uiColor: .secondarySystemGroupedBackground)))
                }
        }
        .buttonStyle(PressableStyle())
    }
}

// MARK: - Шаблоны

enum HabitTemplates {
    static func all(isPro: Bool) -> [Habit] {
        [
            Habit(name: String(localized: "Drink water"), icon: .emoji("💧"), colorIndex: 5, reminder: nil,
                  partOfDay: .anytime, target: isPro ? 8 : nil, unit: isPro ? String(localized: "glasses") : nil),
            Habit(name: String(localized: "Workout"), icon: .emoji("💪"), colorIndex: 0,
                  schedule: HabitSchedule(kind: .weekly, timesPerWeek: 3), reminder: ReminderTime(hour: 19, minute: 0)),
            Habit(name: String(localized: "Read"), icon: .emoji("📚"), colorIndex: 7, reminder: ReminderTime(hour: 21, minute: 0)),
            Habit(name: String(localized: "Meditate"), icon: .emoji("🧘"), colorIndex: 4, reminder: ReminderTime(hour: 8, minute: 0)),
            Habit(name: String(localized: "Walk"), icon: .emoji("🚶"), colorIndex: 3, reminder: nil, partOfDay: .afternoon),
            Habit(name: String(localized: "Go to bed on time"), icon: .emoji("😴"), colorIndex: 8, reminder: ReminderTime(hour: 22, minute: 30)),
        ]
    }
}

struct TemplatesGrid: View {
    @Environment(HabitStore.self) private var store
    var onPick: (Habit) -> Void

    private let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

    var body: some View {
        LazyVGrid(columns: columns, spacing: 10) {
            ForEach(HabitTemplates.all(isPro: store.data.isPro)) { habit in
                Button {
                    onPick(habit)
                } label: {
                    HStack(spacing: 10) {
                        HabitIconView(icon: habit.icon, color: Palette.color(habit.colorIndex), size: 34)
                        Text(habit.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.primary)
                            .multilineTextAlignment(.leading)
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(10)
                    .frame(maxHeight: .infinity)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color(uiColor: .secondarySystemGroupedBackground)))
                }
                .buttonStyle(PressableStyle())
            }
        }
    }
}

// MARK: - Карточка прогресса дня

struct DayProgressCard: View {
    let progress: DayProgress
    let isFuture: Bool
    var celebrate: Bool = false
    @State private var confetti = 0

    private var allDone: Bool { progress.total > 0 && progress.done == progress.total }

    private var headline: String {
        if progress.total == 0 { return String(localized: "Free day") }
        if allDone { return String(localized: "All done!") }
        return String(localized: "\(progress.done) of \(progress.total)")
    }

    private var subtitle: String {
        if progress.total == 0 { return String(localized: "Time to rest") }
        if allDone { return String(localized: "Great job, keep it up") }
        if isFuture { return Fmt.habitsPlanned(progress.total) }
        return Fmt.habitsLeft(progress.total - progress.done)
    }

    var body: some View {
        HStack(spacing: 18) {
            ZStack {
                ProgressRing(progress: progress.fraction, lineWidth: 10, color: .accentColor)
                if allDone {
                    Image(systemName: "checkmark")
                        .font(.title2.weight(.heavy))
                        .foregroundStyle(Color.accentColor)
                        .transition(.scale.combined(with: .opacity))
                } else {
                    Text(verbatim: "\(Int((progress.fraction * 100).rounded()))%")
                        .font(.subheadline.weight(.bold))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        // Кольцо фиксированного размера: при крупном шрифте «68%» обрезалось до «6…».
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                }
            }
            .frame(width: 72, height: 72)
            .overlay { ConfettiBurst(trigger: confetti) }

            VStack(alignment: .leading, spacing: 4) {
                Text(headline)
                    .font(.title3.weight(.bold))
                    .contentTransition(.numericText())
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .card(padding: 18, cornerRadius: 26)
        .animation(.spring(response: 0.5, dampingFraction: 0.8), value: progress)
        // Только когда день закрыли сейчас, а не при переключении на уже выполненный день.
        .sensoryFeedback(.success, trigger: allDone) { old, new in celebrate && new && !old }
        .onChange(of: allDone) { old, new in
            if celebrate && new && !old { confetti += 1 }
        }
    }
}

/// Небольшой салют, когда все привычки дня выполнены.
struct ConfettiBurst: View {
    let trigger: Int

    private struct Piece: Identifiable {
        let id = UUID()
        let color: Color
        let angle: Double
        let distance: CGFloat
        let size: CGFloat
        let spin: Double
    }

    @State private var pieces: [Piece] = []
    @State private var fired = false

    var body: some View {
        ZStack {
            ForEach(pieces) { piece in
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(piece.color)
                    .frame(width: piece.size, height: piece.size * 0.6)
                    .rotationEffect(.degrees(fired ? piece.spin : 0))
                    .offset(x: fired ? cos(piece.angle) * piece.distance : 0,
                            y: fired ? sin(piece.angle) * piece.distance + 30 : 0)
                    .opacity(fired ? 0 : 1)
            }
        }
        .allowsHitTesting(false)
        .onChange(of: trigger) { _, _ in
            pieces = (0..<40).map { _ in
                Piece(color: Palette.colors.randomElement() ?? .orange,
                      angle: .random(in: 0...(2 * .pi)),
                      distance: .random(in: 70...190),
                      size: .random(in: 6...10),
                      spin: .random(in: -360...360))
            }
            fired = false
            DispatchQueue.main.async {
                withAnimation(.easeOut(duration: 1.2)) { fired = true }
            }
        }
    }
}

// MARK: - Карточка привычки

struct HabitCard: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    enum TimerInfo: Equatable {
        case running(ClosedRange<Date>)
        case idle(Int)
    }

    let habit: Habit
    let status: CheckStatus?
    let hasNote: Bool
    let streak: Int
    let target: Int
    let count: Int
    let weekDone: Int?
    var isMinimum: Bool = false
    var chainName: String? = nil
    var healthText: String? = nil
    var timer: TimerInfo? = nil
    let canToggle: Bool
    /// Привычка открыта справа (широкий экран iPhone Duo).
    var isSelected: Bool = false
    let zoom: Namespace.ID
    var onOpen: () -> Void
    var onToggle: () -> Void

    private var color: Color { Palette.color(habit.colorIndex) }
    private var isDone: Bool { status == .done }

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onOpen) {
                HStack(spacing: 14) {
                    HabitIconView(icon: habit.icon, color: color, size: 46)
                        .zoomSource(id: habit.id, in: zoom)
                        .saturation(status == .skipped ? 0.2 : 1)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(habit.name)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Color.primary)
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)
                        details
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle())
            .accessibilityIdentifier("habit.open.\(habit.id.uuidString)")

            Button(action: onToggle) {
                CheckMark(
                    status: status,
                    color: color,
                    size: 34,
                    progress: target > 1 ? Double(count) / Double(target) : 0,
                    countText: target > 1 && count > 0 && !isDone ? "\(count)" : nil
                )
                .symbolEffect(.bounce, value: isDone)
            }
            .buttonStyle(PressableStyle(scale: 0.82))
            .accessibilityIdentifier("habit.toggle.\(habit.id.uuidString)")
            .disabled(!canToggle)
            .opacity(canToggle ? 1 : 0.35)
            .sensoryFeedback(trigger: count) { _, _ in isDone ? .success : .selection }
            .sensoryFeedback(trigger: status) { _, new in new == .done ? .success : .selection }
            .accessibilityLabel(isDone ? String(localized: "Uncheck") : String(localized: "Mark as done"))
        }
        .padding(14)
        .background {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color(uiColor: .secondarySystemGroupedBackground))
                .overlay {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(color.opacity(isDone ? 0.14 : 0))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(isSelected ? color : .clear, lineWidth: 2)
                }
        }
        .opacity(status == .skipped ? 0.75 : 1)
        .animation(.spring(response: 0.35, dampingFraction: 0.75), value: status)
    }

    @ViewBuilder
    private var details: some View {
        // При крупном шрифте строка подробностей не влезала («8:…»): по одной в строке, с переносом.
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 10))
        layout {
            if status == .skipped {
                Text("Skipped")
            }
            if isMinimum && isDone {
                Label(String(localized: "Minimum"), systemImage: "tortoise.fill")
            }
            if let chainName, status == nil {
                Label(String(localized: "After: \(chainName)"), systemImage: "link")
            }
            if let reminder = habit.reminder {
                Label(reminder.text, systemImage: "bell.fill")
            }
            if target > 1 {
                Label(amountText, systemImage: "target")
            }
            if let healthText, habit.health != nil {
                // Сердце «Здоровья»: видно, что прогресс берётся из Apple Health (App Review 2.5.1).
                Label {
                    Text(healthText)
                } icon: {
                    Image(systemName: "heart.fill").foregroundStyle(HealthIcon.tint)
                }
                .accessibilityLabel(Text("Apple Health: \(healthText)"))
            }
            switch timer {
            case .running(let range):
                Label {
                    Text(timerInterval: range, countsDown: true)
                        .monospacedDigit()
                } icon: {
                    Image(systemName: "timer")
                }
                .foregroundStyle(Palette.color(habit.colorIndex))
            case .idle(let minutes):
                Label(String(localized: "\(minutes) min"), systemImage: "timer")
            case nil:
                EmptyView()
            }
            if let perDay = habit.wordsPerDay, habit.isWords {
                Label(String(localized: "\(perDay) words"), systemImage: "character.book.closed.fill")
            }
            if let weekDone {
                Label(String(localized: "\(weekDone) of \(habit.schedule.timesPerWeek) this week"), systemImage: "calendar")
            }
            if streak > 0 {
                Label("\(streak)", systemImage: "flame.fill")
                    .foregroundStyle(Color.orange)
            }
            if hasNote {
                Image(systemName: "note.text")
            }
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
        .labelStyle(CompactLabelStyle())
        .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
    }

    private var amountText: String {
        let unit = (habit.unit ?? "").trimmingCharacters(in: .whitespaces)
        return unit.isEmpty ? "\(count)/\(target)" : "\(count)/\(target) \(unit)"
    }
}
