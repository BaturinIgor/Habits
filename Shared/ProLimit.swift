import Foundation

// Бесплатный лимит после конца Pro (1.9.2).
//
// Когда Pro закончился, активными остаются 5 привычек, остальные встают на паузу: их видно, история на месте,
// но отмечать их нельзя, а напоминаний, виджетов и часов для них нет. С Pro они сразу возвращаются.
// Дни такой паузы не считаются пропусками, поэтому серии не сгорают.

/// Дни, когда привычка стояла на паузе из-за бесплатного лимита. `to == nil`: пауза ещё идёт.
/// Дни хранятся ключами yyyy-MM-dd, как отметки: переезд в другой часовой пояс их не сдвигает.
struct ProLock: Codable, Hashable {
    var from: String
    var to: String?

    func contains(_ day: String) -> Bool {
        day >= from && (to.map { day <= $0 } ?? true)
    }
}

/// Что было выбрано из Pro, когда он закончился. С возвращением Pro ставим обратно.
struct ProLooks: Codable, Hashable {
    var backgroundID: String?
    var avatarID: String?
    var appLock: Bool?
    var petSpecies: String?
    /// На кого его заменили: если человек потом выбрал другого, выбор не трогаем.
    var petFallback: String?
    var icon: String?
}

extension Habit {
    /// Сейчас на паузе из-за бесплатного лимита.
    var isLocked: Bool { proLocks.last.map { $0.to == nil } ?? false }
}

extension AppData {
    func isLocked(_ habitID: UUID) -> Bool {
        habits.first { $0.id == habitID }?.isLocked ?? false
    }

    /// Этот день попадает на паузу. Отметка за день до паузы (с часов без связи, из старого уведомления) засчитывается.
    func isLocked(_ habitID: UUID, day: String) -> Bool {
        habits.first { $0.id == habitID }?.proLocks.contains { $0.contains(day) } ?? false
    }

    /// Можно ли сейчас убрать привычку из активных. После первого выбора отмеченную сегодня меняем только завтра:
    /// иначе, меняя пятёрку по кругу, можно отмечать все привычки каждый день.
    func canSwapOut(_ habit: Habit, now: Date = Date()) -> Bool {
        !freeChoiceMade || habit.isLocked || status(habit.id, day: DayKey.make(now)) != .done
    }

    /// Группы, куда можно перенести привычку. Привычки чужой группы не входят в лимит, поэтому,
    /// пока что-то стоит на паузе, переносить туда свои нельзя.
    func availableGroups(for habit: Habit) -> [HabitGroup] {
        guard !isPro, !lockedHabits.isEmpty else { return sortedGroups }
        return sortedGroups.filter { $0.id == habit.groupID || ($0.family?.isOwner ?? true) }
    }

    /// Активные привычки, которыми можно пользоваться.
    var usableHabits: [Habit] { activeHabits.filter { !$0.isLocked } }

    /// Привычки на паузе из-за бесплатного лимита.
    var lockedHabits: [Habit] { activeHabits.filter(\.isLocked) }

    /// Привычки, на которые действует бесплатный лимит. Привычки из чужой семейной группы не трогаем:
    /// ими делится другой человек.
    var limitedHabits: [Habit] {
        let joined = Set(groups.filter { $0.family.map { !$0.isOwner } ?? false }.map(\.id))
        return activeHabits.filter { habit in habit.groupID.map { !joined.contains($0) } ?? true }
    }

    /// Показать на «Сегодня» карточку с выбором: Pro закончился, а человек ещё не выбрал свои 5 привычек.
    var needsFreeChoice: Bool { !isPro && !freeChoiceMade && !lockedHabits.isEmpty }

    /// Приводит паузы в соответствие с Pro и лимитом. Возвращает true, если что-то поменялось.
    @discardableResult
    mutating func updateProLocks(now: Date = Date(), calendar: Calendar = .app) -> Bool {
        let choiceBefore = freeChoiceMade
        let idsBefore = freeHabitIDs
        let locksBefore = proLocks

        var locked = Set<UUID>()
        let limited = limitedHabits
        if isPro {
            // В следующий раз, когда Pro закончится, спросим снова.
            freeChoiceMade = false
        } else if limited.count > Self.freeHabitLimit {
            let chosen = Set(freeHabitIDs)
            var kept = limited.filter { chosen.contains($0.id) }.prefix(Self.freeHabitLimit).map(\.id)
            // Не хватает до пяти: сначала те, что и так активны, потом по порядку в списке.
            let rest = limited.filter { !kept.contains($0.id) }
            for habit in rest.filter({ !$0.isLocked }) + rest.filter(\.isLocked) where kept.count < Self.freeHabitLimit {
                kept.append(habit.id)
            }
            freeHabitIDs = kept
            locked = Set(limited.map(\.id)).subtracting(kept)
        }

        let today = calendar.startOfDay(for: now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? today
        let todayKey = DayKey.make(today, calendar: calendar)
        let yesterdayKey = DayKey.make(yesterday, calendar: calendar)
        let tomorrowKey = DayKey.make(tomorrow, calendar: calendar)
        for index in habits.indices {
            let id = habits[index].id
            var ranges = proLocks[id.uuidString] ?? []
            let isOpen = ranges.last.map { $0.to == nil } ?? false
            if locked.contains(id), !isOpen {
                // Сегодня уже отмечена: этот день остаётся в истории и в серии.
                ranges.append(ProLock(from: status(id, day: todayKey) == nil ? todayKey : tomorrowKey))
            } else if !locked.contains(id), isOpen, let last = ranges.popLast() {
                // Паузу короче дня не запоминаем.
                if last.from <= yesterdayKey {
                    ranges.append(ProLock(from: last.from, to: yesterdayKey))
                }
            }
            proLocks[id.uuidString] = ranges.isEmpty ? nil : ranges
            if habits[index].proLocks != ranges { habits[index].proLocks = ranges }
        }
        // Удалённые привычки.
        let known = Set(habits.map(\.id.uuidString))
        proLocks = proLocks.filter { known.contains($0.key) }

        return choiceBefore != freeChoiceMade || idsBefore != freeHabitIDs || locksBefore != proLocks
    }
}
